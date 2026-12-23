<#
.SYNOPSIS
    删除超长路径（超过 260 字符）的目录，修复 scoop cleanup / Remove-Item 的“未能找到路径的一部分”。

.DESCRIPTION
    Windows PowerShell 5.1 的 Remove-Item 受 MAX_PATH（260 字符）限制，遇到 Electron/Node
    应用里层层嵌套的资源文件（例如 workbuddy 里 ...\skills\tencent-private-docs\smartcanvas\
    template\career_growth_books_and_movies_recommendations.mdx 正好 260 字符）时，会抛出
    DirectoryNotFoundException，导致 scoop cleanup 半途而废。

    本脚本用两种方式绕过该限制，并在删除后做存在性校验：

      1. LongPath —— 给路径加 \\?\ 前缀，交给 .NET 直接调用 Win32 长路径 API 递归删除；
      2. Robocopy —— 用空目录 /MIR 镜像目标目录，先清空内容（robocopy 原生支持长路径），
                     再删空壳目录。

    默认 Auto：LongPath 失败自动降级 Robocopy，仍失败再用 cmd rd /s /q 兜底。

    两种调用方式：
      -Path <目录...>    删除指定的目录（或文件），可传多个；
      -ScoopApp <名字>   清理某个 Scoop 应用 apps\<名字>\ 下除 current 指向版本之外的全部
                         旧版本目录，即 scoop cleanup <名字> 失败后的“收尾”。若 current 缺失
                         或指向的版本已不存在（scoop uninstall 中途失败等），则按卸载残留
                         处理：删掉全部版本目录、残留的 current 链接和空的 apps\<名字> 目录。

    安全护栏：
      * 拒绝删除盘符根目录、共享根目录、层级过浅的一级目录（如 D:\Applications）；
      * 拒绝删除 %SCOOP%、%SCOOP%\apps、%SystemRoot%、%ProgramFiles%、%USERPROFILE% 等受保护目录，
        也拒绝删除 Scoop 根目录的上级目录；
      * 目标是 junction / 符号链接时只删链接本身，不递归进入链接指向的目标。

.PARAMETER Path
    要删除的目录（或文件）路径。按字面路径处理，不展开通配符。

.PARAMETER ScoopApp
    Scoop 应用名。自动定位 Scoop 根目录（优先 $env:SCOOP，其次 scoop 命令所在的 shims 上级，
    最后 scoop prefix scoop），删除 apps\<ScoopApp> 下所有旧版本目录，保留 current 指向的版本；
    若 current 缺失/失效，则连残留 current 链接与空的应用目录一并清除（卸载残留清理）。

.PARAMETER Method
    删除方式：Auto（默认，自动降级）/ LongPath（仅 \\?\ 方式）/ Robocopy（仅镜像方式）。

.PARAMETER WhatIf
    仅显示将删除什么，不真正删除（CmdletBinding 自带）。

.EXAMPLE
    .\scripts\scoop-fix-longpath.ps1 -ScoopApp workbuddy

    清理 workbuddy 的所有旧版本残留目录（保留 current 指向的版本）。

.EXAMPLE
    .\scripts\scoop-fix-longpath.ps1 -Path 'D:\Applications\Scoop\apps\workbuddy\5.11.4.44121853'

    删除单个残留版本目录，默认 Auto 方式。

.EXAMPLE
    .\scripts\scoop-fix-longpath.ps1 -Path 'D:\Applications\Scoop\apps\workbuddy\5.11.4.44121853' -Method Robocopy -WhatIf

    预演用 robocopy 镜像方式删除，不实际执行。

.NOTES
    退出码：0 全部成功；1 有目标删除失败。
#>
[CmdletBinding(DefaultParameterSetName = 'Path', SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [Parameter(ParameterSetName = 'Path', Mandatory = $true, Position = 0, ValueFromPipeline = $true)]
    [Alias('FullName', 'LiteralPath')]
    [string[]]$Path,

    [Parameter(ParameterSetName = 'ScoopApp', Mandatory = $true)]
    [string]$ScoopApp,

    [ValidateSet('Auto', 'LongPath', 'Robocopy')]
    [string]$Method = 'Auto'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

#region 路径工具

function ConvertTo-LongPath {
    param([Parameter(Mandatory = $true)][string]$FullPath)

    if ($FullPath.StartsWith('\\?\')) { return $FullPath }
    if ($FullPath.StartsWith('\\'))   { return '\\?\UNC\' + $FullPath.Substring(2) }
    return '\\?\' + $FullPath
}

function Get-FullLiteralPath {
    param([Parameter(Mandatory = $true)][string]$InputPath)

    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InputPath)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }   # 保留 "D:\" 这种根路径原样
    return $full
}

function Assert-SafeTarget {
    param([Parameter(Mandatory = $true)][string]$FullPath)

    # 盘符根 / UNC 共享根
    if ($FullPath -match '^[A-Za-z]:\\?$')            { throw "拒绝删除盘符根目录：$FullPath" }
    if ($FullPath -match '^\\\\[^\\]+\\[^\\]+\\?$')   { throw "拒绝删除共享根目录：$FullPath" }

    # 本地路径至少要有 3 段（D:\a\b），防止手滑删掉 D:\Applications 这类一级目录
    if ($FullPath -notmatch '^\\\\') {
        $segs = @($FullPath -split '\\' | Where-Object { $_ -ne '' })
        if ($segs.Count -lt 3) { throw "路径层级过浅，拒绝删除：$FullPath" }
    }

    $protected = New-Object 'System.Collections.Generic.List[string]'
    foreach ($v in @($env:SCOOP, $env:SystemRoot, $env:WINDIR, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:USERPROFILE)) {
        if ($v) { $protected.Add($v.TrimEnd('\')) }
    }
    if ($env:SCOOP) { $protected.Add((Join-Path $env:SCOOP.TrimEnd('\') 'apps')) }

    foreach ($p in $protected) {
        if ($FullPath -ieq $p) { throw "拒绝删除受保护目录：$FullPath" }
    }

    # 不允许删除 Scoop 根目录的上级目录
    if ($env:SCOOP) {
        $root = $env:SCOOP.TrimEnd('\')
        if ($root.StartsWith($FullPath + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "目标是 Scoop 根目录的上级，拒绝删除：$FullPath"
        }
    }
}

#endregion

#region 两种删除实现

function Clear-LongPathAttributes {
    # 递归清掉只读/隐藏/系统属性，避免 .NET 或 robocopy 因属性删不掉
    param([Parameter(Mandatory = $true)][string]$LongPath)

    $mask = [int]([System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)
    $stack = New-Object 'System.Collections.Generic.Stack[string]'
    $stack.Push($LongPath)

    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        try {
            foreach ($f in [System.IO.Directory]::EnumerateFiles($dir)) {
                try {
                    $a = [int][System.IO.File]::GetAttributes($f)
                    if ($a -band $mask) { [System.IO.File]::SetAttributes($f, [System.IO.FileAttributes]($a -band (-bnot $mask))) }
                } catch { }
            }
            foreach ($d in [System.IO.Directory]::EnumerateDirectories($dir)) {
                try {
                    $a = [int][System.IO.File]::GetAttributes($d)
                    if ($a -band [int][System.IO.FileAttributes]::ReparsePoint) { continue }   # 不进入链接
                    if ($a -band $mask) { [System.IO.File]::SetAttributes($d, [System.IO.FileAttributes]($a -band (-bnot $mask))) }
                    $stack.Push($d)
                } catch { }
            }
        } catch { }
    }
}

function Remove-ByLongPath {
    # 做法一：\\?\ 前缀 + .NET 长路径 API
    param(
        [Parameter(Mandatory = $true)][string]$FullPath,
        [Parameter(Mandatory = $true)][bool]$IsDirectory
    )

    $long = ConvertTo-LongPath $FullPath

    if ($IsDirectory) {
        try {
            [System.IO.Directory]::Delete($long, $true)
        } catch {
            # 常见失败原因：只读/隐藏属性，清掉后重试一次
            Clear-LongPathAttributes -LongPath $long
            [System.IO.Directory]::Delete($long, $true)
        }
    } else {
        try {
            [System.IO.File]::Delete($long)
        } catch {
            [System.IO.File]::SetAttributes($long, [System.IO.FileAttributes]::Normal)
            [System.IO.File]::Delete($long)
        }
    }
}

function Remove-ByRobocopy {
    # 做法二：空目录 /MIR 镜像目标，清空内容后删空壳
    param([Parameter(Mandatory = $true)][string]$FullPath)

    $empty = Join-Path ([System.IO.Path]::GetTempPath()) ('scoop-fix-empty-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $empty -Force | Out-Null
    try {
        $null = & robocopy.exe $empty $FullPath /MIR /NFL /NDL /NJH /NJS /NP /R:1 /W:0 2>&1
        $code = $LASTEXITCODE
        # robocopy 退出码 0-7 均视为成功（镜像时通常返回 2），>=8 才是真失败
        if ($code -ge 8) { throw "robocopy 退出码 $code，未能清空目标" }
    } finally {
        Remove-Item -LiteralPath $empty -Recurse -Force -ErrorAction SilentlyContinue
    }

    # robocopy 不删目标目录本身，这里删空壳
    $long = ConvertTo-LongPath $FullPath
    try {
        [System.IO.Directory]::Delete($long, $false)
    } catch {
        Clear-LongPathAttributes -LongPath $long
        [System.IO.Directory]::Delete($long, $false)
    }
}

function Remove-ByCmdRd {
    # 兜底：cmd 的 rd /s /q 配合 \\?\ 前缀
    param([Parameter(Mandatory = $true)][string]$FullPath)

    $long = ConvertTo-LongPath $FullPath
    $null = & cmd.exe /c rd /s /q $long 2>&1
}

#endregion

#region 主流程

function Remove-LongPathItem {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$TargetPath,
        [string]$Method = 'Auto'
    )

    $full = Get-FullLiteralPath $TargetPath
    try {
        Assert-SafeTarget -FullPath $full
    } catch {
        Write-Host "  [fail] $($_.Exception.Message)"
        return $false
    }

    $long  = ConvertTo-LongPath $full
    $isDir = [System.IO.Directory]::Exists($long)
    $isFile = $false
    if (-not $isDir) { $isFile = [System.IO.File]::Exists($long) }

    if (-not $isDir -and -not $isFile) {
        Write-Host "  [skip] 不存在：$full"
        return $true
    }

    # junction / 符号链接：只删链接，绝不递归进目标
    if ($isDir) {
        $attr = [int][System.IO.File]::GetAttributes($long)
        if ($attr -band [int][System.IO.FileAttributes]::ReparsePoint) {
            if (-not $PSCmdlet.ShouldProcess($full, '删除目录链接（不进入链接目标）')) { return $true }
            [System.IO.Directory]::Delete($long, $false)
            Write-Host "  [ ok ] 已删除链接（不进入目标）：$full"
            return $true
        }
    }

    $kind = if ($isDir) { '目录' } else { '文件' }
    if (-not $PSCmdlet.ShouldProcess($full, "递归删除$kind")) { return $true }

    if ($Method -eq 'Auto') { $plan = @('LongPath', 'Robocopy', 'CmdRd') } else { $plan = @($Method) }

    $errors = @()
    foreach ($m in $plan) {
        $err = $null
        try {
            switch ($m) {
                'LongPath' { Remove-ByLongPath -FullPath $full -IsDirectory $isDir }
                'Robocopy' {
                    if (-not $isDir) { throw 'Robocopy 只适用于目录' }
                    Remove-ByRobocopy -FullPath $full
                }
                'CmdRd' {
                    if (-not $isDir) { throw 'cmd rd 只适用于目录' }
                    Remove-ByCmdRd -FullPath $full
                }
            }
        } catch {
            $err = $_.Exception.Message
        }

        if (-not $err) {
            if (-not [System.IO.Directory]::Exists($long) -and -not [System.IO.File]::Exists($long)) {
                Write-Host "  [ ok ] 已删除（$m）：$full"
                return $true
            }
            $err = '命令未报错，但目标仍然存在'
        }
        $errors += "$m 失败：$err"
    }

    Write-Host "  [fail] 删除失败：$full"
    foreach ($e in $errors) { Write-Host "         $e" }
    if ($Method -ne 'Auto') { Write-Host "         可改用 -Method Auto 让脚本自动降级重试" }
    return $false
}

function Get-ScoopRoot {
    if ($env:SCOOP) { return $env:SCOOP.TrimEnd('\') }

    $cmd = Get-Command scoop -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) {
        $shimDir = Split-Path -Parent $cmd.Source
        if ((Split-Path -Leaf $shimDir) -ieq 'shims') { return (Split-Path -Parent $shimDir) }
    }

    try {
        $prefix = & scoop prefix scoop 2>$null | Select-Object -First 1
        if ($prefix) {
            # <root>\apps\scoop\current -> 往上三层就是 <root>
            return (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $prefix)))
        }
    } catch { }

    return $null
}

$exitCode = 0

if ($PSCmdlet.ParameterSetName -eq 'ScoopApp') {
    $root = Get-ScoopRoot
    if (-not $root) {
        Write-Host "[fail] 找不到 Scoop 根目录，请先设置 `$env:SCOOP 后重试"
        exit 1
    }

    $appDir = Join-Path (Join-Path $root 'apps') $ScoopApp
    if (-not (Test-Path -LiteralPath $appDir)) {
        Write-Host "[fail] 应用目录不存在：$appDir"
        exit 1
    }

    # 找出 current 指向的版本，保留它；current 缺失或指向的版本已不存在时视为卸载/安装残留
    $current = Join-Path $appDir 'current'
    $currentItem = $null
    $currentLeaf = $null
    try { $currentItem = Get-Item -LiteralPath $current -Force -ErrorAction SilentlyContinue } catch { }
    if ($currentItem) {
        $target = @($currentItem.Target)[0]
        if ($target) { $currentLeaf = Split-Path -Leaf ($target.TrimEnd('\')) }
    }
    $hasValidCurrent = $false
    if ($currentLeaf -and (Test-Path -LiteralPath (Join-Path $appDir $currentLeaf) -PathType Container)) {
        $hasValidCurrent = $true
    }
    if (-not $currentItem) { Write-Host "[warn] 未找到 current 链接，按卸载残留处理" }
    elseif (-not $hasValidCurrent) { Write-Host "[warn] current 指向的版本不存在（$currentLeaf），按卸载残留处理" }

    $targets = @(Get-ChildItem -LiteralPath $appDir -Force -Directory | Where-Object {
        $_.Name -ne 'current' -and -not ($hasValidCurrent -and $_.Name -eq $currentLeaf)
    })

    $keepLabel = if ($hasValidCurrent) { "保留 current -> $currentLeaf" } else { '无有效 current' }
    if ($targets.Count -eq 0) {
        Write-Host "应用 $ScoopApp 下没有需要清理的版本目录（$keepLabel）"
    } else {
        Write-Host "清理 $ScoopApp 的残留版本目录（$keepLabel）："
        foreach ($t in $targets) {
            if (-not (Remove-LongPathItem -TargetPath $t.FullName -Method $Method)) { $exitCode = 1 }
        }
    }

    if ($exitCode -eq 0 -and -not $hasValidCurrent) {
        # 卸载中断 / 安装损坏：当前没有可用版本，清掉残留 current 链接（只删链接）与空的应用目录
        if ($currentItem -and -not (Remove-LongPathItem -TargetPath $current -Method $Method)) { $exitCode = 1 }
        if ($exitCode -eq 0) {
            $remain = @(Get-ChildItem -LiteralPath $appDir -Force -ErrorAction SilentlyContinue)
            if ($remain.Count -eq 0) {
                try {
                    [System.IO.Directory]::Delete((ConvertTo-LongPath $appDir), $false)
                    Write-Host "  [ ok ] 已移除卸载残留的空应用目录：$appDir"
                } catch {
                    Write-Host "  [fail] 无法移除应用目录 ${appDir}：$($_.Exception.Message)"
                    $exitCode = 1
                }
            } else {
                Write-Host "[warn] 应用目录仍有其他文件，保留：$appDir"
            }
        }
    }

    if ($exitCode -eq 0) {
        if ($hasValidCurrent) {
            Write-Host "[ ok ] 完成。可再执行 scoop cleanup $ScoopApp 确认无残留。"
        } else {
            Write-Host "[ ok ] 完成，已清除卸载残留（$ScoopApp）。"
        }
    } else {
        Write-Host "[fail] 部分目录未能删除，请查看上面的失败原因。"
    }
    exit $exitCode
}

foreach ($p in $Path) {
    if (-not (Remove-LongPathItem -TargetPath $p -Method $Method)) { $exitCode = 1 }
}

exit $exitCode

#endregion
