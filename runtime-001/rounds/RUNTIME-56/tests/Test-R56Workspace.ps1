#requires -Version 5.1
<#
  Test-R56Workspace.ps1
  RUNTIME-56 / Worker A：R56.Workspace.psm1 的确定性回归测试（零模型调用、可离线重跑）。

  用法：
    powershell -NoProfile -ExecutionPolicy Bypass -File Test-R56Workspace.ps1 [-ModulePath <psm1>] [-OutDir <dir>]

  输出协议：
    每条用例一行：PASS <id> :: <detail> 或 FAIL <id> :: <detail>
    结尾一行：    R56-WORKSPACE-SUMMARY failures=<n> total=<n>
    结果同时写入 <OutDir>/test-output.json
    全通过 exit 0，有失败 exit 1。
#>

[CmdletBinding()]
param(
    [string]$ModulePath,
    [string]$OutDir
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ModulePath)) {
    $ModulePath = Join-Path (Join-Path (Join-Path $scriptDir '..') 'impl\workspace') 'R56.Workspace.psm1'
}
if ([string]::IsNullOrWhiteSpace($OutDir)) {
    $OutDir = Join-Path $scriptDir 'out'
}

$moduleAbs = [IO.Path]::GetFullPath($ModulePath)
$outAbs = [IO.Path]::GetFullPath($OutDir)
if (-not (Test-Path -LiteralPath $outAbs)) { $null = New-Item -ItemType Directory -Path $outAbs -Force }

if (-not (Test-Path -LiteralPath $moduleAbs)) {
    Write-Host ("FAIL SETUP :: 模块不存在: {0}" -f $moduleAbs)
    Write-Host 'R56-WORKSPACE-SUMMARY failures=1 total=1'
    exit 1
}

Import-Module $moduleAbs -Force -ErrorAction Stop

# 工作目录放在脚本同级（沙箱内可写），跑完清理
$workRoot = Join-Path $scriptDir ('.work-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$results = New-Object System.Collections.ArrayList

function Add-R56CaseResult {
    param([string]$Id, [bool]$Pass, [string]$Detail)

    $at = (Get-Date).ToUniversalTime().ToString('o')
    $null = $results.Add([pscustomobject]@{
            id     = $Id
            pass   = $Pass
            detail = $Detail
            atUtc  = $at
        })
    $tag = if ($Pass) { 'PASS' } else { 'FAIL' }
    Write-Host ("{0} {1} :: {2}" -f $tag, $Id, $Detail)
}

# 用例包装：任何异常都判 FAIL，不中断后续用例
function Invoke-R56Case {
    param([string]$Id, [scriptblock]$Body)

    try {
        $detail = & $Body
        Add-R56CaseResult -Id $Id -Pass $true -Detail ([string]$detail)
    }
    catch {
        Add-R56CaseResult -Id $Id -Pass $false -Detail ($_.Exception.Message -replace '\s+', ' ')
    }
}

function New-R56CaseDir {
    param([string]$Name)

    $d = Join-Path $workRoot $Name
    $null = New-Item -ItemType Directory -Path $d -Force
    return $d
}

function Set-R56File {
    param([string]$Path, [string]$Content)

    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false)))
}

function Assert-R56True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

$null = New-Item -ItemType Directory -Path $workRoot -Force

try {
    # -----------------------------------------------------------------------
    # SCOPE：作用域判定
    # -----------------------------------------------------------------------
    Invoke-R56Case -Id 'SCOPE-in' -Body {
        $r = New-R56CaseDir 'scope-in'
        Set-R56File (Join-Path $r 'dir\a.txt') 'a'
        $s = New-R56WriteScope -Root $r -Paths @('dir/*')
        $okIn = Test-R56PathInScope -Scope $s -Path 'dir/a.txt'
        $okAbs = Test-R56PathInScope -Scope $s -Path (Join-Path $r 'dir\a.txt')
        Assert-R56True (($okIn -eq $true) -and ($okAbs -eq $true)) 'dir/a.txt 应被 dir/* 接受（相对与绝对均需接受）'
        "接受 dir/a.txt（相对=True 绝对=$okAbs）"
    }

    Invoke-R56Case -Id 'SCOPE-out' -Body {
        $r = New-R56CaseDir 'scope-out'
        Set-R56File (Join-Path $r 'dir2\a.txt') 'x'
        $s = New-R56WriteScope -Root $r -Paths @('dir/*')
        $ok = Test-R56PathInScope -Scope $s -Path 'dir2/a.txt'
        Assert-R56True ($ok -eq $false) "dir2/a.txt 必须被 dir/* 拒绝，实际=$ok"
        '拒绝 dir2/a.txt'
    }

    Invoke-R56Case -Id 'SCOPE-nested' -Body {
        $r = New-R56CaseDir 'scope-nested'
        Set-R56File (Join-Path $r 'dir\sub\a.txt') 'n'
        Set-R56File (Join-Path $r 'dirx\a.txt') 'y'
        $s = New-R56WriteScope -Root $r -Paths @('dir')
        $deep = Test-R56PathInScope -Scope $s -Path (Join-Path $r 'dir\sub\a.txt')
        $sibling = Test-R56PathInScope -Scope $s -Path (Join-Path $r 'dirx\a.txt')
        Assert-R56True ($deep -eq $true) 'dir 形式必须接受 dir/sub/a.txt'
        Assert-R56True ($sibling -eq $false) 'dir 形式必须拒绝 dirx/a.txt'
        '接受 dir/sub/a.txt，拒绝 dirx/a.txt'
    }

    Invoke-R56Case -Id 'SCOPE-normalized-separators' -Body {
        $r = New-R56CaseDir 'scope-sep'
        Set-R56File (Join-Path $r 'dir\a.txt') 'a'
        $s = New-R56WriteScope -Root $r -Paths @('DIR\*')
        $okBack = Test-R56PathInScope -Scope $s -Path 'dir\a.txt'
        $okMixed = Test-R56PathInScope -Scope $s -Path 'dir/sub/../a.txt'
        Assert-R56True ($okBack -eq $true) '反斜杠与大小写必须归一后接受'
        Assert-R56True ($okMixed -eq $true) '含 .. 的路径必须归一后接受'
        '反斜杠/大小写/.. 归一后均接受'
    }

    # -----------------------------------------------------------------------
    # SNAPSHOT：快照与差异
    # -----------------------------------------------------------------------
    Invoke-R56Case -Id 'SNAPSHOT-stable' -Body {
        $r = New-R56CaseDir 'snap-stable'
        Set-R56File (Join-Path $r 'inside\a.txt') 'a'
        Set-R56File (Join-Path $r 'inside\sub\b.txt') 'bb'
        $s = New-R56WriteScope -Root $r -Paths @('inside/*')
        $s1 = New-R56ScopeSnapshot -Root $r -Scope $s
        $s2 = New-R56ScopeSnapshot -Root $r -Scope $s
        Assert-R56True ($s1.manifestSha256 -eq $s2.manifestSha256) ("两次快照 manifest 不一致: {0} vs {1}" -f $s1.manifestSha256, $s2.manifestSha256)
        Assert-R56True ($s1.count -eq 2) "快照文件数应为 2，实际=$($s1.count)"
        "manifest 稳定 $($s1.manifestSha256.Substring(0,12))… count=$($s1.count)"
    }

    Invoke-R56Case -Id 'SNAPSHOT-detects-modify' -Body {
        $r = New-R56CaseDir 'snap-modify'
        $f = Join-Path $r 'inside\a.txt'
        Set-R56File $f 'aaaa'
        $s = New-R56WriteScope -Root $r -Paths @('inside/*')
        $before = New-R56ScopeSnapshot -Root $r -Scope $s
        Set-R56File $f 'aaab'
        $after = New-R56ScopeSnapshot -Root $r -Scope $s
        $d = Compare-R56ScopeSnapshot -Before $before -After $after
        $mod = [string[]]@($d.modified)
        Assert-R56True ($mod.Count -eq 1 -and $mod[0] -eq 'inside/a.txt') ("modified 应为 inside/a.txt，实际=[{0}]" -f ($mod -join ','))
        Assert-R56True (@($d.added).Count -eq 0 -and @($d.deleted).Count -eq 0) '不应出现新增/删除'
        ("modified=[{0}] changed=[{1}]" -f ($mod -join ','), (@($d.changed) -join ','))
    }

    Invoke-R56Case -Id 'SNAPSHOT-detects-add' -Body {
        $r = New-R56CaseDir 'snap-add'
        Set-R56File (Join-Path $r 'inside\a.txt') 'a'
        $s = New-R56WriteScope -Root $r -Paths @('inside/*')
        $before = New-R56ScopeSnapshot -Root $r -Scope $s
        Set-R56File (Join-Path $r 'inside\new.txt') 'n'
        $after = New-R56ScopeSnapshot -Root $r -Scope $s
        $d = Compare-R56ScopeSnapshot -Before $before -After $after
        $add = [string[]]@($d.added)
        Assert-R56True ($add.Count -eq 1 -and $add[0] -eq 'inside/new.txt') ("added 应为 inside/new.txt，实际=[{0}]" -f ($add -join ','))
        ("added=[{0}] changed=[{1}]" -f ($add -join ','), (@($d.changed) -join ','))
    }

    Invoke-R56Case -Id 'SNAPSHOT-detects-delete' -Body {
        $r = New-R56CaseDir 'snap-del'
        $f = Join-Path $r 'inside\gone.txt'
        Set-R56File $f 'g'
        Set-R56File (Join-Path $r 'inside\keep.txt') 'k'
        $s = New-R56WriteScope -Root $r -Paths @('inside/*')
        $before = New-R56ScopeSnapshot -Root $r -Scope $s
        Remove-Item -LiteralPath $f -Force
        $after = New-R56ScopeSnapshot -Root $r -Scope $s
        $d = Compare-R56ScopeSnapshot -Before $before -After $after
        $del = [string[]]@($d.deleted)
        Assert-R56True ($del.Count -eq 1 -and $del[0] -eq 'inside/gone.txt') ("deleted 应为 inside/gone.txt，实际=[{0}]" -f ($del -join ','))
        ("deleted=[{0}] changed=[{1}]" -f ($del -join ','), (@($d.changed) -join ','))
    }

    # -----------------------------------------------------------------------
    # OUTOFSCOPE：git status --porcelain 解析
    # -----------------------------------------------------------------------
    Invoke-R56Case -Id 'OUTOFSCOPE-detects-dirty-outside' -Body {
        $r = New-R56CaseDir 'oos-detects'
        $s = New-R56WriteScope -Root $r -Paths @('inside/*')
        $porcelain = @(
            ' M outside/x.txt',
            ' M inside/a.txt',
            '?? outside/y.txt'
        )
        $bad = [string[]]@(Get-R56OutOfScopeChanges -Root $r -Scope $s -StatusPorcelain $porcelain)
        Assert-R56True ($bad.Count -eq 2) ("越界路径数应为 2，实际={0} [{1}]" -f $bad.Count, ($bad -join ','))
        Assert-R56True (-not ($bad -contains 'inside/a.txt')) '作用域内路径不得出现在越界结果里'
        Assert-R56True (($bad -contains 'outside/x.txt') -and ($bad -contains 'outside/y.txt')) '必须报出 outside/x.txt 与 outside/y.txt'
        ("越界=[{0}]" -f ($bad -join ','))
    }

    Invoke-R56Case -Id 'OUTOFSCOPE-ignores-garbage' -Body {
        $r = New-R56CaseDir 'oos-garbage'
        $s = New-R56WriteScope -Root $r -Paths @('inside/*')
        $porcelain = @(
            'usage: git status [<options>] [--] [<pathspec>...]',
            'fatal: not a git repository (or any of the parent directories): .git',
            'error: unknown option `zzz''',
            '# branch.oid 1234abcd',
            '',
            ' M outside/really.txt'
        )
        $bad = [string[]]@(Get-R56OutOfScopeChanges -Root $r -Scope $s -StatusPorcelain $porcelain)
        Assert-R56True ($bad.Count -eq 1) ("应只报 1 条真实越界，实际={0} [{1}]" -f $bad.Count, ($bad -join ','))
        Assert-R56True ($bad[0] -eq 'outside/really.txt') ("唯一越界应为 outside/really.txt，实际={0}" -f $bad[0])
        ("越界=[{0}]（帮助文本已忽略）" -f ($bad -join ','))
    }

    # -----------------------------------------------------------------------
    # LEASE：单写者租约
    # -----------------------------------------------------------------------
    Invoke-R56Case -Id 'LEASE-single-writer' -Body {
        $r = New-R56CaseDir 'lease-single'
        $ld = Join-Path $r '_leases'
        $s = New-R56WriteScope -Root $r -Paths @('inside/*')
        $null = New-R56Lease -LeaseDir $ld -TaskId 'task-a' -Scope $s
        $threw = $false
        $msg = ''
        try { $null = New-R56Lease -LeaseDir $ld -TaskId 'task-b' -Scope $s }
        catch { $threw = $true; $msg = $_.Exception.Message }
        Assert-R56True $threw '同作用域第二个任务获取租约必须抛错'
        Assert-R56True (-not [string]::IsNullOrWhiteSpace($msg)) '抛错信息不得为空'
        ("第二个租约抛错: {0}" -f ($msg -replace '\s+', ' '))
    }

    Invoke-R56Case -Id 'LEASE-release-then-acquire' -Body {
        $r = New-R56CaseDir 'lease-release'
        $ld = Join-Path $r '_leases'
        $s = New-R56WriteScope -Root $r -Paths @('inside/*')
        $null = New-R56Lease -LeaseDir $ld -TaskId 'task-a' -Scope $s
        $released = [string[]]@(Remove-R56Lease -LeaseDir $ld -TaskId 'task-a')
        Assert-R56True ($released.Count -eq 1) ("释放应删除 1 个租约文件，实际={0}" -f $released.Count)
        $again = $null
        $threw = $false
        try { $again = New-R56Lease -LeaseDir $ld -TaskId 'task-b' -Scope $s } catch { $threw = $true }
        Assert-R56True (-not $threw) '释放后其他任务应能获取租约'
        Assert-R56True ($again.taskId -eq 'task-b') '新租约持有者应为 task-b'
        # 不存在的租约释放：安静返回
        $none = [string[]]@(Remove-R56Lease -LeaseDir $ld -TaskId 'no-such-task')
        Assert-R56True ($none.Count -eq 0) '释放不存在的租约必须安静返回空'
        '释放后可再获取，且重复释放安静返回'
    }

    Invoke-R56Case -Id 'LEASE-different-scope-both-ok' -Body {
        $r = New-R56CaseDir 'lease-different'
        $ld = Join-Path $r '_leases'
        $s1 = New-R56WriteScope -Root $r -Paths @('inside/a/*')
        $s2 = New-R56WriteScope -Root $r -Paths @('inside/b/*')
        $l1 = New-R56Lease -LeaseDir $ld -TaskId 'task-a' -Scope $s1
        $l2 = New-R56Lease -LeaseDir $ld -TaskId 'task-b' -Scope $s2
        Assert-R56True ($l1.scopeSignature -ne $l2.scopeSignature) '不同作用域签名必须不同'
        Assert-R56True (Test-Path -LiteralPath $l1.leaseFile) 'task-a 租约文件应存在'
        Assert-R56True (Test-Path -LiteralPath $l2.leaseFile) 'task-b 租约文件应存在'
        '不同作用域两个租约共存'
    }

    # 陈旧租约：持有者进程已不存在时必须可回收，否则一次崩溃会永久占住作用域。
    # （R56 集成阶段实测到：派发器异常退出后，同一作用域再也无法派发。）
    Invoke-R56Case -Id 'LEASE-stale-holder-reclaimed' -Body {
        $r = New-R56CaseDir 'lease-stale'
        $ld = Join-Path $r '_leases'
        $s = New-R56WriteScope -Root $r -Paths @('inside/a/*')
        $sig = (New-R56Lease -LeaseDir $ld -TaskId 'dead-task' -Scope $s).scopeSignature

        # 伪造一个 pid 极大且必定不存在的持有者，模拟异常退出的陈旧租约
        $deadPid = 999999
        $leaseFile = Join-Path $ld "$sig.lease.json"
        $fake = [pscustomobject]@{
            taskId = 'dead-task'; scopeRoot = [string]$s.root; paths = [string[]]@($s.paths)
            scopeSignature = $sig; pid = $deadPid
            createdUtc = (Get-Date).ToUniversalTime().ToString('o')
        }
        [IO.File]::WriteAllText($leaseFile, ($fake | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))

        # 持有者已死 -> 新任务必须能拿到租约，且陈旧租约被归档到 stale/
        $l = New-R56Lease -LeaseDir $ld -TaskId 'live-task' -Scope $s
        Assert-R56True ($l.taskId -eq 'live-task') '陈旧租约应被回收给新任务'
        Assert-R56True (Test-Path -LiteralPath (Join-Path $ld 'stale')) '陈旧租约应被归档留证'
        '陈旧租约可回收'
    }
}
finally {
    if (Test-Path -LiteralPath $workRoot) {
        try { Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction Stop } catch { }
    }
}

$total = $results.Count
$failures = @($results | Where-Object { -not $_.pass }).Count
$summaryLine = "R56-WORKSPACE-SUMMARY failures=$failures total=$total"

$payload = [pscustomobject]@{
    schema   = 'r56-workspace-test-output/v1'
    ranAtUtc = (Get-Date).ToUniversalTime().ToString('o')
    failures = [int]$failures
    total    = [int]$total
    results  = [object[]]@($results.ToArray())
}
$jsonPath = Join-Path $outAbs 'test-output.json'
# 用带 BOM 的 UTF-8 落盘：PowerShell 5.1 的 Get-Content 默认按 ANSI 读，无 BOM 会中文乱码且 JSON 解析失败
[IO.File]::WriteAllText($jsonPath, ($payload | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($true)))

Write-Host $summaryLine

if ($failures -gt 0) { exit 1 }
exit 0