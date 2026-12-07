#requires -Version 5.1
# =====================================================================
# Test-R56SelfCheck.ps1
# RUNTIME-56 自检脚本：验证 workspace 与 retry 两个模块能被加载、
# 关键导出函数可用，并在真实临时目录上验证作用域、快照、租约、
# 持久化重试台账、重试上限与终态聚合的实际行为。
#
# 设计约束：
#   * PowerShell 5.1 兼容，只使用系统自带能力，零外部命令、零模型调用。
#   * 全部断言在当前进程主线程顺序执行，不使用后台作业或子进程。
#   * 每条用例输出一行 PASS/FAIL，末行输出汇总；有失败时退出码为 1。
#   * 临时目录建在 $env:TEMP 下，脚本结束（含异常）时在 finally 中删除。
#
# 用法：
#   powershell -NoProfile -ExecutionPolicy Bypass -File Test-R56SelfCheck.ps1
# =====================================================================

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:Failures = 0
$script:Total = 0
$script:Scope = $null
$script:LedgerPath = $null
$script:LeaseA = $null
$script:Snapshot1Sha = $null

# ---------------------------------------------------------------------
# 输出与断言辅助
# ---------------------------------------------------------------------

function Add-SelfCheckResult {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][bool]$Pass,
        [AllowEmptyString()][string]$Detail = ''
    )

    $script:Total++
    if (-not $Pass) { $script:Failures++ }

    $text = ([string]$Detail) -replace '\s+', ' '
    $tag = if ($Pass) { 'PASS' } else { 'FAIL' }
    Write-Output ('{0} {1} :: {2}' -f $tag, $Id, $text)
}

# 单条用例包装：用例体抛异常即判 FAIL，不中断后续用例。
function Invoke-SelfCheck {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][scriptblock]$Body
    )

    try {
        $detail = & $Body
        Add-SelfCheckResult -Id $Id -Pass $true -Detail ([string]$detail)
    }
    catch {
        Add-SelfCheckResult -Id $Id -Pass $false -Detail ($_.Exception.Message)
    }
}

function Assert-SelfCheck {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) { throw [string]$Message }
}

function Write-SelfCheckFile {
    param([string]$Path, [string]$Content)

    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        $null = New-Item -ItemType Directory -Path $parent -Force
    }
    [IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-SelfCheckShortSha {
    param([string]$Sha)

    if ([string]::IsNullOrEmpty($Sha) -or $Sha.Length -lt 8) { return [string]$Sha }
    return $Sha.Substring(0, 8)
}

# ---------------------------------------------------------------------
# 路径推导：一律基于 $PSScriptRoot，不依赖当前工作目录
# ---------------------------------------------------------------------

$workspaceModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\impl\workspace\R56.Workspace.psm1'))
$retryModulePath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\impl\retry\R56.Retry.psm1'))

$requiredFunctions = @(
    'New-R56WriteScope',
    'Test-R56PathInScope',
    'New-R56ScopeSnapshot',
    'New-R56Lease',
    'Remove-R56Lease',
    'New-R56AttemptLedger',
    'Register-R56Attempt',
    'Test-R56RetryAllowed',
    'Get-R56RunOutcome'
)

$tempBase = $env:TEMP
if ([string]::IsNullOrWhiteSpace($tempBase)) { $tempBase = [IO.Path]::GetTempPath() }
$script:TempRoot = Join-Path $tempBase ('R56-selfcheck-' + [guid]::NewGuid().ToString('N'))
$workRoot = Join-Path $script:TempRoot 'work'
$leaseDir = Join-Path $script:TempRoot 'leases'

$exitCode = 0

try {
    # -----------------------------------------------------------------
    # 0. 准备临时工作区（真实的文件系统写入）
    # -----------------------------------------------------------------
    $null = New-Item -ItemType Directory -Path $script:TempRoot -Force
    Write-SelfCheckFile (Join-Path $workRoot 'allowed\a.txt') 'alpha'
    Write-SelfCheckFile (Join-Path $workRoot 'denied\b.txt') 'beta'

    # -----------------------------------------------------------------
    # 1. 两个模块能否从 $PSScriptRoot 推导出的位置加载
    # -----------------------------------------------------------------
    Invoke-SelfCheck -Id 'MODULE-workspace-load' -Body {
        Assert-SelfCheck (Test-Path -LiteralPath $workspaceModulePath -PathType Leaf) "workspace module missing: $workspaceModulePath"
        $m = Import-Module $workspaceModulePath -Force -PassThru -ErrorAction Stop | Select-Object -First 1
        Assert-SelfCheck ($null -ne $m) 'Import-Module returned no module object'
        "module=$($m.Name) path=$workspaceModulePath"
    }

    Invoke-SelfCheck -Id 'MODULE-retry-load' -Body {
        Assert-SelfCheck (Test-Path -LiteralPath $retryModulePath -PathType Leaf) "retry module missing: $retryModulePath"
        $m = Import-Module $retryModulePath -Force -PassThru -ErrorAction Stop | Select-Object -First 1
        Assert-SelfCheck ($null -ne $m) 'Import-Module returned no module object'
        "module=$($m.Name) path=$retryModulePath"
    }

    # 逐个确认 9 个必需函数确实已导出且可解析
    Invoke-SelfCheck -Id 'MODULE-exports' -Body {
        $missing = @()
        foreach ($name in $requiredFunctions) {
            $cmd = Get-Command -Name $name -CommandType Function -ErrorAction SilentlyContinue
            if ($null -eq $cmd) { $missing += $name }
        }
        Assert-SelfCheck ($missing.Count -eq 0) ("missing functions: " + ($missing -join ','))
        "resolved=$($requiredFunctions.Count) missing=0"
    }

    # -----------------------------------------------------------------
    # 2. 写作用域：允许路径通过、越界路径被拒
    # -----------------------------------------------------------------
    Invoke-SelfCheck -Id 'SCOPE-in-scope' -Body {
        $scope = New-R56WriteScope -Root $workRoot -Paths @('allowed/*')
        $rel = Test-R56PathInScope -Scope $scope -Path 'allowed/a.txt'
        $abs = Test-R56PathInScope -Scope $scope -Path (Join-Path $workRoot 'allowed\a.txt')
        Assert-SelfCheck ($rel -eq $true) "relative path allowed/a.txt rejected (got=$rel)"
        Assert-SelfCheck ($abs -eq $true) "absolute path rejected (got=$abs)"
        $script:Scope = $scope
        "relative=True absolute=True signature=$(Get-SelfCheckShortSha ([string]$scope.signature))"
    }

    Invoke-SelfCheck -Id 'SCOPE-out-of-scope' -Body {
        Assert-SelfCheck ($null -ne $script:Scope) 'scope not created (earlier case failed)'
        $denied = Test-R56PathInScope -Scope $script:Scope -Path 'denied/b.txt'
        $sibling = Test-R56PathInScope -Scope $script:Scope -Path 'allowed2/c.txt'
        $outside = Test-R56PathInScope -Scope $script:Scope -Path (Join-Path $script:TempRoot 'other.txt')
        Assert-SelfCheck ($denied -eq $false) "denied/b.txt must be rejected (got=$denied)"
        Assert-SelfCheck ($sibling -eq $false) "allowed2/c.txt must be rejected (got=$sibling)"
        Assert-SelfCheck ($outside -eq $false) "path outside root must be rejected (got=$outside)"
        'denied/b.txt=False allowed2/c.txt=False outside-root=False'
    }

    # -----------------------------------------------------------------
    # 3. 作用域快照：同内容稳定、新增文件后可检测变化
    # -----------------------------------------------------------------
    Invoke-SelfCheck -Id 'SNAPSHOT-stable' -Body {
        Assert-SelfCheck ($null -ne $script:Scope) 'scope not created (earlier case failed)'
        $s1 = New-R56ScopeSnapshot -Root $workRoot -Scope $script:Scope
        $s2 = New-R56ScopeSnapshot -Root $workRoot -Scope $script:Scope
        Assert-SelfCheck ($s1.count -eq 1) "snapshot must contain only the in-scope file (count=$($s1.count))"
        Assert-SelfCheck ($s1.manifestSha256 -eq $s2.manifestSha256) 'repeated snapshot changed manifest sha'
        $script:Snapshot1Sha = [string]$s1.manifestSha256
        "count=$($s1.count) sha=$(Get-SelfCheckShortSha ([string]$s1.manifestSha256)) stable=True"
    }

    Invoke-SelfCheck -Id 'SNAPSHOT-detects-change' -Body {
        Assert-SelfCheck ($null -ne $script:Scope) 'scope not created (earlier case failed)'
        Assert-SelfCheck (-not [string]::IsNullOrWhiteSpace([string]$script:Snapshot1Sha)) 'baseline snapshot missing (earlier case failed)'
        Write-SelfCheckFile (Join-Path $workRoot 'allowed\second.txt') 'second'
        $s3 = New-R56ScopeSnapshot -Root $workRoot -Scope $script:Scope
        Assert-SelfCheck ($s3.count -eq 2) "expected 2 in-scope files after write (count=$($s3.count))"
        Assert-SelfCheck ([string]$s3.manifestSha256 -ne [string]$script:Snapshot1Sha) 'manifest sha did not change after adding a file'
        "count=$($s3.count) shaChanged=True"
    }

    # -----------------------------------------------------------------
    # 4. 单写者租约：创建、续租、冲突拒绝、释放
    # -----------------------------------------------------------------
    Invoke-SelfCheck -Id 'LEASE-create-renew' -Body {
        Assert-SelfCheck ($null -ne $script:Scope) 'scope not created (earlier case failed)'
        $l1 = New-R56Lease -LeaseDir $leaseDir -TaskId 'selfcheck-A' -Scope $script:Scope
        Assert-SelfCheck (Test-Path -LiteralPath $l1.leaseFile -PathType Leaf) "lease file missing: $($l1.leaseFile)"
        $l2 = New-R56Lease -LeaseDir $leaseDir -TaskId 'selfcheck-A' -Scope $script:Scope
        Assert-SelfCheck ([string]$l2.leaseFile -eq [string]$l1.leaseFile) 'same task acquired a different lease file'
        Assert-SelfCheck ([string]$l2.createdUtc -eq [string]$l1.createdUtc) 'renew changed createdUtc (should be preserved)'
        $leaseCount = @(Get-ChildItem -LiteralPath $leaseDir -File -Filter '*.lease.json').Count
        Assert-SelfCheck ($leaseCount -eq 1) "expected 1 lease file (got $leaseCount)"
        $script:LeaseA = $l1
        "taskId=$($l1.taskId) pid=$($l1.pid) files=$leaseCount renewKeptCreatedUtc=True"
    }

    Invoke-SelfCheck -Id 'LEASE-conflict' -Body {
        Assert-SelfCheck ($null -ne $script:LeaseA) 'lease not created (earlier case failed)'
        $threw = $false
        try {
            $null = New-R56Lease -LeaseDir $leaseDir -TaskId 'selfcheck-B' -Scope $script:Scope
        }
        catch {
            $threw = $true
        }
        Assert-SelfCheck $threw 'a second taskId acquired the same scope lease without error'
        'second taskId rejected while first lease is held'
    }

    Invoke-SelfCheck -Id 'LEASE-release' -Body {
        Assert-SelfCheck ($null -ne $script:LeaseA) 'lease not created (earlier case failed)'
        $released = @(Remove-R56Lease -LeaseDir $leaseDir -TaskId 'selfcheck-A')
        Assert-SelfCheck ($released.Count -eq 1) "expected 1 released lease (got $($released.Count))"
        Assert-SelfCheck (-not (Test-Path -LiteralPath $script:LeaseA.leaseFile)) 'lease file still present after release'
        $again = @(Remove-R56Lease -LeaseDir $leaseDir -TaskId 'selfcheck-A')
        Assert-SelfCheck ($again.Count -eq 0) "second release returned $($again.Count) entries (expected 0)"
        $l3 = New-R56Lease -LeaseDir $leaseDir -TaskId 'selfcheck-B' -Scope $script:Scope
        Assert-SelfCheck (Test-Path -LiteralPath $l3.leaseFile -PathType Leaf) 'lease not re-acquirable after release'
        $null = Remove-R56Lease -LeaseDir $leaseDir -TaskId 'selfcheck-B'
        "released=$($released.Count) reacquired=True"
    }

    # -----------------------------------------------------------------
    # 5. 持久化台账：主线程连续 3 次注册，计数不随对象重建回到 0
    # -----------------------------------------------------------------
    Invoke-SelfCheck -Id 'LEDGER-register-3' -Body {
        $script:LedgerPath = Join-Path $script:TempRoot 'ledger\attempts.json'
        $numbers = New-Object System.Collections.ArrayList
        foreach ($i in 1..3) {
            # 每轮都新建 ledger 对象，模拟调用方在循环里重置变量
            $ledger = New-R56AttemptLedger -LedgerPath $script:LedgerPath
            $n = Register-R56Attempt -Ledger $ledger -TaskId 'T-SELF' -Category 'RATE_LIMIT'
            $null = $numbers.Add([int64]$n)
        }
        Assert-SelfCheck (($numbers -join ',') -eq '1,2,3') "attempt numbers were $($numbers -join ',') (expected 1,2,3)"
        Assert-SelfCheck (Test-Path -LiteralPath $script:LedgerPath -PathType Leaf) "ledger file missing: $($script:LedgerPath)"
        "attemptNumbers=$($numbers -join ',') newLedgerObjects=3"
    }

    Invoke-SelfCheck -Id 'LEDGER-count-persist' -Body {
        Assert-SelfCheck (-not [string]::IsNullOrWhiteSpace([string]$script:LedgerPath)) 'ledger not created (earlier case failed)'
        $fresh = New-R56AttemptLedger -LedgerPath $script:LedgerPath
        $count = Get-R56AttemptCount -Ledger $fresh -TaskId 'T-SELF'
        Assert-SelfCheck ($count -eq 3) "count after reload is $count (expected 3; counter must not reset)"
        "count=$count expected=3 freshLedgerObject=True"
    }

    # -----------------------------------------------------------------
    # 6. 重试上限：MaxAttempts=2 且已有 3 次时必须是 EXHAUSTED
    # -----------------------------------------------------------------
    Invoke-SelfCheck -Id 'RETRY-exhausted' -Body {
        Assert-SelfCheck (-not [string]::IsNullOrWhiteSpace([string]$script:LedgerPath)) 'ledger not created (earlier case failed)'
        $r = Test-R56RetryAllowed -LedgerPath $script:LedgerPath -TaskId 'T-SELF' -MaxAttempts 2 -Category 'RATE_LIMIT'
        Assert-SelfCheck ($r.allowed -eq $false) "allowed must be False (got=$($r.allowed))"
        Assert-SelfCheck ($r.retryAllowed -eq $false) "retryAllowed must be False (got=$($r.retryAllowed))"
        Assert-SelfCheck ([string]$r.reason -eq 'EXHAUSTED') "reason must be EXHAUSTED (got=$($r.reason))"
        Assert-SelfCheck ([int64]$r.attempts -eq 3) "attempts must be 3 (got=$($r.attempts))"
        "allowed=False reason=EXHAUSTED attempts=$($r.attempts) maxAttempts=$($r.maxAttempts)"
    }

    Invoke-SelfCheck -Id 'RETRY-first-attempt' -Body {
        Assert-SelfCheck (-not [string]::IsNullOrWhiteSpace([string]$script:LedgerPath)) 'ledger not created (earlier case failed)'
        $r = Test-R56RetryAllowed -LedgerPath $script:LedgerPath -TaskId 'T-FRESH' -MaxAttempts 2 -Category 'OTHER'
        Assert-SelfCheck ($r.allowed -eq $true) "first attempt must be allowed (got=$($r.allowed))"
        Assert-SelfCheck ([string]$r.reason -eq 'FIRST_ATTEMPT') "reason must be FIRST_ATTEMPT (got=$($r.reason))"
        "allowed=True reason=FIRST_ATTEMPT attempts=$($r.attempts)"
    }

    # -----------------------------------------------------------------
    # 7. 终态聚合：成功通过、SKIPPED 失败、空记录证据不足
    # -----------------------------------------------------------------
    Invoke-SelfCheck -Id 'OUTCOME-pass' -Body {
        $records = @([pscustomobject]@{
                taskId            = 'task-pass'
                workerStatus      = 'COMPLETE'
                mainVerdict       = 'ACCEPTED'
                integrationStatus = 'MERGED'
            })
        $o = Get-R56RunOutcome -Records $records
        Assert-SelfCheck ([string]$o.overall -eq 'PASS') "overall must be PASS (got=$($o.overall))"
        Assert-SelfCheck ($o.counts.passed -eq 1) "passed count must be 1 (got=$($o.counts.passed))"
        "overall=PASS passed=$($o.counts.passed) total=$($o.counts.total)"
    }

    Invoke-SelfCheck -Id 'OUTCOME-skipped-fail' -Body {
        $records = @([pscustomobject]@{
                taskId            = 'task-skip'
                workerStatus      = 'INCOMPLETE'
                mainVerdict       = 'REJECTED'
                integrationStatus = 'NOT_MERGED'
                reason            = 'no input'
                skippedCode       = 'SKIPPED_NO_INPUT'
            })
        $o = Get-R56RunOutcome -Records $records
        Assert-SelfCheck ([string]$o.overall -eq 'FAIL') "overall must be FAIL (got=$($o.overall))"
        Assert-SelfCheck ($o.counts.skipped -eq 1) "skipped count must be 1 (got=$($o.counts.skipped))"
        Assert-SelfCheck ($o.counts.passed -eq 0) "passed count must be 0 (got=$($o.counts.passed))"
        "overall=FAIL skipped=$($o.counts.skipped) passed=$($o.counts.passed)"
    }

    Invoke-SelfCheck -Id 'OUTCOME-empty-insufficient' -Body {
        $o = Get-R56RunOutcome -Records @()
        Assert-SelfCheck ([string]$o.overall -eq 'INSUFFICIENT_EVIDENCE') "overall must be INSUFFICIENT_EVIDENCE (got=$($o.overall))"
        Assert-SelfCheck ($o.counts.total -eq 0) "total must be 0 (got=$($o.counts.total))"
        "overall=INSUFFICIENT_EVIDENCE total=0"
    }
}
catch {
    # 未预期异常也要变成一条 FAIL，保证一定输出汇总
    Add-SelfCheckResult -Id 'UNEXPECTED' -Pass $false -Detail ($_.Exception.Message)
}
finally {
    # 只删除本脚本创建的那一个临时目录
    try {
        if (Test-Path -LiteralPath $script:TempRoot) {
            Remove-Item -LiteralPath $script:TempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    catch {
        Write-Output ('WARN cleanup :: ' + ($_.Exception.Message -replace '\s+', ' '))
    }
}

Write-Output ('R56-SELFCHECK-SUMMARY failures={0} total={1}' -f $script:Failures, $script:Total)

if ($script:Failures -gt 0) { $exitCode = 1 } else { $exitCode = 0 }
exit $exitCode
