#requires -Version 5.1
<#
  R56.Workspace.psm1
  RUNTIME-56 / Worker A：工作区写作用域、作用域快照、越界检测、单写者租约。

  设计要点（纯离线、零外部依赖、可重复）：
  * 所有路径统一按 '/' 归一，比较一律大小写不敏感（Windows 语义）。
  * 作用域条目两种语义：
      - 不带 '*'：目录边界匹配。'dir' 接受 'dir'、'dir/sub/a.txt'，拒绝 'dirx/a.txt'。
      - 以 '*' 结尾：字符串前缀匹配。'dir/*' 等价于前缀 'dir/'；
        'src/R56*' 可匹配 'src/R56.Workspace.psm1'（前缀不必是目录边界）。
  * 快照只统计作用域内文件，忽略任意层级的 '.git' 目录；manifest 按 path 的 Ordinal 序
    以 "path:sha256" 用 LF 连接后取 SHA256，故同一目录重复快照结果稳定。
  * 租约文件名为 '<作用域签名>.lease.json'，同一作用域签名同一时刻只允许一个任务持有；
    持有者不同即抛错。签名由 root + 排序后的归一化条目派生，进程重启后仍可复算。
  * 本模块只导出任务书要求的 7 个函数；其余为私有辅助函数。
#>

Set-StrictMode -Version Latest

# ---------------------------------------------------------------------------
# 私有辅助：路径归一 / 排序 / 目录边界判断 / git 路径反转义
# ---------------------------------------------------------------------------

function Get-R56NormAbs {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$Base
    )

    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'R56: 路径不能为空' }

    $p = $Path.Trim() -replace '\\', '/'
    if (-not [IO.Path]::IsPathRooted($p)) {
        if ([string]::IsNullOrWhiteSpace($Base)) { throw "R56: 相对路径 '$Path' 缺少基目录" }
        $p = (Join-Path $Base $p)
    }

    $full = [IO.Path]::GetFullPath($p)
    $full = $full -replace '\\', '/'
    $full = [regex]::Replace($full, '/{2,}', '/')

    if ($full.Length -gt 1 -and $full.EndsWith('/')) {
        # 保留盘符根（如 'f:/'），其余去掉尾部斜杠
        if (-not ($full -match '^[A-Za-z]:/$')) { $full = $full.TrimEnd('/') }
    }

    return $full.ToLowerInvariant()
}

function Get-R56SortedOrdinal {
    param([System.Collections.IEnumerable]$Items)

    $arr = [string[]]@($Items | ForEach-Object { [string]$_ })
    [Array]::Sort($arr, [StringComparer]::Ordinal)
    return $arr
}

function Test-R56UnderPath {
    param([string]$Target, [string]$Prefix)

    if ($Target -eq $Prefix) { return $true }
    $p = $Prefix
    if (-not $p.EndsWith('/')) { $p = "$p/" }
    return $Target.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)
}

function Get-R56RelPath {
    param([string]$Abs, [string]$Root)

    if ($Abs -eq $Root) { return '.' }
    $r = $Root
    if (-not $r.EndsWith('/')) { $r = "$r/" }
    if ($Abs.StartsWith($r, [StringComparison]::OrdinalIgnoreCase)) { return $Abs.Substring($r.Length) }
    return $Abs
}

function ConvertFrom-R56GitPath {
    param([string]$Text)

    $t = $Text.Trim()
    if ($t.Length -ge 2 -and $t.StartsWith('"') -and $t.EndsWith('"')) {
        $inner = $t.Substring(1, $t.Length - 2)
        $inner = $inner -replace '\\\\', '\'
        $inner = $inner -replace '\\"', '"'
        $inner = $inner -replace '\\t', "`t"
        $inner = $inner -replace '\\n', "`n"
        $t = $inner
    }
    return ($t -replace '\\', '/')
}

function Get-R56ScopeSignature {
    param([Parameter(Mandatory = $true)]$Scope)

    $entryTexts = New-Object System.Collections.ArrayList
    foreach ($n in @($Scope.normalized)) {
        if ($n.kind -eq 'prefix') { $null = $entryTexts.Add('p|' + [string]$n.prefix) }
        else { $null = $entryTexts.Add('d|' + [string]$n.abs) }
    }
    $sorted = [string[]]@(Get-R56SortedOrdinal -Items $entryTexts)
    $payload = ([string]$Scope.root) + "`n" + [string]::Join("`n", $sorted)

    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($payload)
        return [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '').ToLowerInvariant()
    }
    finally { $sha.Dispose() }
}

# ---------------------------------------------------------------------------
# 公开函数 1：New-R56WriteScope
# ---------------------------------------------------------------------------

function New-R56WriteScope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string[]]$Paths
    )

    $rootAbs = Get-R56NormAbs -Path $Root -Base (Get-Location).Path
    $rawList = [string[]]@($Paths)
    if ($rawList.Count -lt 1) { throw 'R56: 写作用域至少需要一个条目' }

    $normList = New-Object System.Collections.ArrayList
    $rawKeep = New-Object System.Collections.ArrayList

    foreach ($item in $rawList) {
        if ([string]::IsNullOrWhiteSpace($item)) { throw 'R56: 写作用域条目不能为空' }

        $rawText = $item.Trim()
        $t = $rawText -replace '\\', '/'
        $t = [regex]::Replace($t, '/{2,}', '/')

        $isPrefix = $t.EndsWith('*')
        if ($isPrefix) { $body = $t.Substring(0, $t.Length - 1) } else { $body = $t }

        if ([string]::IsNullOrEmpty($body)) { throw "R56: 条目 '$rawText' 会匹配整个根，请显式列出子路径" }
        if ($body -eq '.' -or $body -eq './') { throw "R56: 条目 '$rawText' 等价于整个根，请显式列出子路径" }
        $null = $rawKeep.Add($rawText)

        if ([IO.Path]::IsPathRooted($body)) {
            $absCore = Get-R56NormAbs -Path $body
            $relText = Get-R56RelPath -Abs $absCore -Root $rootAbs
        }
        else {
            $relText = $body
            while ($relText.StartsWith('./')) { $relText = $relText.Substring(2) }
            $relText = $relText.TrimEnd('/')
            if ($relText -eq '' -or $relText -eq '.') { throw "R56: 条目 '$rawText' 等价于整个根，请显式列出子路径" }
            $absCore = Get-R56NormAbs -Path $relText -Base $rootAbs
        }

        if ($isPrefix) {
            if ($body.EndsWith('/')) { $prefixAbs = "$absCore/" } else { $prefixAbs = $absCore }
            $null = $normList.Add([pscustomobject]@{
                    raw    = $rawText
                    kind   = 'prefix'
                    rel    = $relText
                    abs    = $absCore
                    prefix = $prefixAbs
                })
        }
        else {
            $null = $normList.Add([pscustomobject]@{
                    raw    = $rawText
                    kind   = 'dir'
                    rel    = $relText
                    abs    = $absCore
                    prefix = $null
                })
        }
    }

    $scope = [pscustomobject]@{
        PSTypeName = 'R56.WriteScope'
        root       = $rootAbs
        paths      = [string[]]$rawKeep.ToArray()
        normalized = [object[]]@($normList.ToArray())
    }
    $scope | Add-Member -NotePropertyName signature -NotePropertyValue (Get-R56ScopeSignature -Scope $scope)
    return $scope
}

# ---------------------------------------------------------------------------
# 公开函数 2：Test-R56PathInScope
# ---------------------------------------------------------------------------

function Test-R56PathInScope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Scope,
        [Parameter(Mandatory = $true)][string]$Path
    )

    if ($null -eq $Scope -or -not $Scope.PSObject.Properties['normalized']) {
        throw 'R56: -Scope 必须是 New-R56WriteScope 返回的作用域对象'
    }

    $target = Get-R56NormAbs -Path $Path -Base ([string]$Scope.root)

    foreach ($n in @($Scope.normalized)) {
        if ($n.kind -eq 'prefix') {
            if ($target.StartsWith([string]$n.prefix, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        else {
            if (Test-R56UnderPath -Target $target -Prefix ([string]$n.abs)) { return $true }
        }
    }

    return $false
}

# ---------------------------------------------------------------------------
# 公开函数 3：New-R56ScopeSnapshot
# ---------------------------------------------------------------------------

function New-R56ScopeSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)]$Scope
    )

    $rootAbs = Get-R56NormAbs -Path $Root -Base (Get-Location).Path
    $map = @{}

    if (Test-Path -LiteralPath $rootAbs) {
        $items = @(Get-ChildItem -LiteralPath $rootAbs -Recurse -File -Force -ErrorAction Stop)
        foreach ($fi in $items) {
            $full = $fi.FullName -replace '\\', '/'
            $rel = $full.Substring($rootAbs.Length).TrimStart('/')
            if ($rel -match '(^|/)\.git(/|$)') { continue }
            if (-not (Test-R56PathInScope -Scope $Scope -Path $full)) { continue }

            $hash = (Get-FileHash -LiteralPath $fi.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
            $map[$rel] = [pscustomobject]@{
                path   = $rel
                sha256 = $hash
                bytes  = [long]$fi.Length
            }
        }
    }

    $keys = [string[]]@(Get-R56SortedOrdinal -Items @($map.Keys))
    $lines = New-Object System.Collections.ArrayList
    foreach ($k in $keys) { $null = $lines.Add(('{0}:{1}' -f $k, $map[$k].sha256)) }
    $manifest = [string]::Join("`n", [string[]]$lines.ToArray())

    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $manifestSha = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($manifest))).Replace('-', '').ToLowerInvariant()
    }
    finally { $sha.Dispose() }

    $files = New-Object System.Collections.ArrayList
    foreach ($k in $keys) { $null = $files.Add($map[$k]) }

    return [pscustomobject]@{
        PSTypeName     = 'R56.ScopeSnapshot'
        root           = $rootAbs
        files          = [object[]]@($files.ToArray())
        count          = $keys.Count
        manifestSha256 = $manifestSha
        takenUtc       = (Get-Date).ToUniversalTime().ToString('o')
    }
}

# ---------------------------------------------------------------------------
# 公开函数 4：Compare-R56ScopeSnapshot
# ---------------------------------------------------------------------------

function Compare-R56ScopeSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Before,
        [Parameter(Mandatory = $true)]$After
    )

    $b = @{}
    foreach ($f in @($Before.files)) { $b[[string]$f.path] = [string]$f.sha256 }
    $a = @{}
    foreach ($f in @($After.files)) { $a[[string]$f.path] = [string]$f.sha256 }

    $addedList = New-Object System.Collections.ArrayList
    $modifiedList = New-Object System.Collections.ArrayList
    $deletedList = New-Object System.Collections.ArrayList

    foreach ($p in @($a.Keys)) {
        if (-not $b.ContainsKey($p)) { $null = $addedList.Add([string]$p) }
        elseif ($b[$p] -ne $a[$p]) { $null = $modifiedList.Add([string]$p) }
    }
    foreach ($p in @($b.Keys)) {
        if (-not $a.ContainsKey($p)) { $null = $deletedList.Add([string]$p) }
    }

    $added = [string[]]@(Get-R56SortedOrdinal -Items $addedList)
    $modified = [string[]]@(Get-R56SortedOrdinal -Items $modifiedList)
    $deleted = [string[]]@(Get-R56SortedOrdinal -Items $deletedList)

    $union = New-Object System.Collections.ArrayList
    foreach ($p in @($added + $modified + $deleted)) { $null = $union.Add([string]$p) }
    $changed = [string[]]@(Get-R56SortedOrdinal -Items $union)

    return [pscustomobject]@{
        PSTypeName = 'R56.ScopeDiff'
        added      = $added
        modified   = $modified
        deleted    = $deleted
        changed    = $changed
    }
}

# ---------------------------------------------------------------------------
# 公开函数 5：Get-R56OutOfScopeChanges
# ---------------------------------------------------------------------------

function Get-R56OutOfScopeChanges {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)]$Scope,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][AllowEmptyString()][string[]]$StatusPorcelain
    )

    # 合法 porcelain v1 状态字符（X/Y 两位）。'# ' 注释行、usage/fatal 等文本天然不匹配。
    $statusChars = ' MARCUDT?!'
    $found = New-Object System.Collections.ArrayList
    $seen = @{}

    foreach ($rawLine in @($StatusPorcelain)) {
        if ($null -eq $rawLine) { continue }
        $line = [string]$rawLine
        if ($line.Length -lt 4) { continue }
        if ($line[2] -ne ' ') { continue }
        if ($statusChars.IndexOf($line[0]) -lt 0) { continue }
        if ($statusChars.IndexOf($line[1]) -lt 0) { continue }
        if ($line[0] -eq '!' -and $line[1] -eq '!') { continue }   # --ignored 条目不是变更

        $rest = $line.Substring(3).Trim()
        if ($rest -eq '') { continue }

        $candidates = New-Object System.Collections.ArrayList
        $arrow = $rest.IndexOf(' -> ')
        if ($arrow -ge 0) {
            # 重命名/复制：两侧路径都算真实变更路径
            $null = $candidates.Add((ConvertFrom-R56GitPath $rest.Substring(0, $arrow)))
            $null = $candidates.Add((ConvertFrom-R56GitPath $rest.Substring($arrow + 4)))
        }
        else {
            $null = $candidates.Add((ConvertFrom-R56GitPath $rest))
        }

        foreach ($cand in $candidates) {
            if ([string]::IsNullOrWhiteSpace([string]$cand)) { continue }
            $norm = ([string]$cand).Trim()
            if ($norm.EndsWith('/')) { $norm = $norm.TrimEnd('/') }
            if ($norm -eq '') { continue }
            if ($seen.ContainsKey($norm)) { continue }
            if (Test-R56PathInScope -Scope $Scope -Path $norm) { continue }
            $seen[$norm] = $true
            $null = $found.Add($norm)
        }
    }

    return [string[]]@(Get-R56SortedOrdinal -Items $found)
}

# ---------------------------------------------------------------------------
# 公开函数 6：New-R56Lease
# ---------------------------------------------------------------------------

function New-R56Lease {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$LeaseDir,
        [Parameter(Mandatory = $true)][string]$TaskId,
        [Parameter(Mandatory = $true)]$Scope
    )

    if ([string]::IsNullOrWhiteSpace($TaskId)) { throw 'R56: TaskId 不能为空' }

    $dirAbs = Get-R56NormAbs -Path $LeaseDir -Base (Get-Location).Path
    if (-not (Test-Path -LiteralPath $dirAbs)) { $null = New-Item -ItemType Directory -Path $dirAbs -Force }

    $sig = Get-R56ScopeSignature -Scope $Scope
    $leasePath = Join-Path $dirAbs ("$sig.lease.json")
    $createdUtc = (Get-Date).ToUniversalTime().ToString('o')

    if (Test-Path -LiteralPath $leasePath) {
        $existing = $null
        try { $existing = ([IO.File]::ReadAllText($leasePath, [Text.Encoding]::UTF8) | ConvertFrom-Json) }
        catch { $existing = $null }

        if ($null -ne $existing) {
            $holder = [string]$existing.taskId
            if ($holder -ne $TaskId) {
                # 陈旧租约回收：持有者进程已不存在说明它异常退出、没来得及释放。
                # 不回收会让一次崩溃永久占住作用域（R56 集成阶段实测到）。
                $holderPid = 0
                if ($existing.PSObject.Properties['pid'] -and $null -ne $existing.pid) { $holderPid = [int]$existing.pid }
                $holderAlive = ($holderPid -gt 0) -and [bool](Get-Process -Id $holderPid -ErrorAction SilentlyContinue)
                if ($holderAlive) {
                    throw ("R56: 写作用域租约冲突，已被其他任务占用（scope={0}, holder={1}, pid={2}, createdUtc={3}）" -f `
                            $sig, $holder, $existing.pid, $existing.createdUtc)
                }
                # 未激活的陈旧租约：记录后直接覆盖。
                try {
                    $staleDir = Join-Path $dirAbs 'stale'
                    if (-not (Test-Path -LiteralPath $staleDir)) { $null = New-Item -ItemType Directory -Path $staleDir -Force }
                    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssfffZ')
                    Copy-Item -LiteralPath $leasePath -Destination (Join-Path $staleDir ("$sig.stale-$stamp.json")) -Force
                } catch { }
            }
            # 同一任务重复获取：保留原始创建时间，视为续租
            if ($existing.PSObject.Properties['createdUtc'] -and -not [string]::IsNullOrWhiteSpace([string]$existing.createdUtc)) {
                $createdUtc = [string]$existing.createdUtc
            }
        }
    }

    $record = [pscustomobject]@{
        taskId          = $TaskId
        scopeRoot       = [string]$Scope.root
        paths           = [string[]]@($Scope.paths)
        scopeSignature  = $sig
        pid             = $PID
        createdUtc      = $createdUtc
    }

    $json = $record | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText($leasePath, $json, (New-Object Text.UTF8Encoding($false)))

    return [pscustomobject]@{
        PSTypeName     = 'R56.Lease'
        taskId         = $TaskId
        leaseFile      = $leasePath
        scopeSignature = $sig
        scopeRoot      = [string]$Scope.root
        paths          = [string[]]@($Scope.paths)
        pid            = $PID
        createdUtc     = $createdUtc
    }
}

# ---------------------------------------------------------------------------
# 公开函数 7：Remove-R56Lease
# ---------------------------------------------------------------------------

function Remove-R56Lease {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$LeaseDir,
        [Parameter(Mandatory = $true)][string]$TaskId
    )

    $dirAbs = Get-R56NormAbs -Path $LeaseDir -Base (Get-Location).Path
    if (-not (Test-Path -LiteralPath $dirAbs)) { return [string[]]@() }

    $released = New-Object System.Collections.ArrayList
    $files = @(Get-ChildItem -LiteralPath $dirAbs -File -Filter '*.lease.json' -ErrorAction SilentlyContinue)
    foreach ($f in $files) {
        $obj = $null
        try { $obj = ([IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) | ConvertFrom-Json) }
        catch { $obj = $null }
        if ($null -eq $obj) { continue }
        if ([string]$obj.taskId -ne $TaskId) { continue }

        Remove-Item -LiteralPath $f.FullName -Force
        $null = $released.Add([string]$f.FullName)
    }

    return [string[]]@(Get-R56SortedOrdinal -Items $released)
}

Export-ModuleMember -Function New-R56WriteScope, Test-R56PathInScope, New-R56ScopeSnapshot,
    Compare-R56ScopeSnapshot, Get-R56OutOfScopeChanges, New-R56Lease, Remove-R56Lease