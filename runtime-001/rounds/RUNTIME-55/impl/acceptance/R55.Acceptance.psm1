#requires -Version 5.1
<#
  RUNTIME-55 任务契约与 Main 独立验收模块（TASK-04）。

  与 R54 的关键差别（本模块存在的理由）：
  R54 的 Invoke-R54MainReview 把期望值做成普通参数 -ExpectedSum / -ExpectedSourceLines，
  调用方理论上可传 -ExpectedSourceLines 999 把 REJECTED 翻成 ACCEPTED。
  R55 不允许任何调用方（包括派发脚本、Worker 提示词、inject 标志、testMode）提供期望值：
    * 期望值只来自 Main 在派发前生成并落盘的 task contract；
    * 该契约的 SHA256 在派发前冻结，验收时用 -ContractSha256 强制比对；
    * 本模块没有 Expected* 参数，也没有 testMode / injected / forceVerdict 开关。

  三个状态必须分别保存，互不代替：
    workerStatus       Worker 自己 final 帧里的自报（读不到就是 INCOMPLETE）
    mainVerdict        Main 依据契约与交付物独立判定
    integrationStatus  是否并入正式交付

  无法观察不等于通过：契约哈希不符、交付物缺失、字段不可解析一律不得判 ACCEPTED。
#>
Set-StrictMode -Version 2.0

$script:R55ContractSchema   = 'r55.task-contract/1'
$script:R55AcceptanceSchema = 'r55.acceptance/1'
$script:R55RecordSchema     = 'r55.task-record/1'

$script:R55WorkerStatuses      = @('COMPLETE', 'FAILED', 'STALLED', 'TIMED_OUT', 'CANCELLED', 'INCOMPLETE')
$script:R55MainVerdicts        = @('ACCEPTED', 'REJECTED', 'INSUFFICIENT_EVIDENCE')
$script:R55IntegrationStatuses = @('MERGED', 'NOT_MERGED')

function Get-R55Now {
  param($NowUtc)
  if ($NowUtc -is [scriptblock]) { return [datetime](& $NowUtc) }
  if ($null -eq $NowUtc) { return (Get-Date).ToUniversalTime() }
  return [datetime]$NowUtc
}

function Get-R55FileSha256 {
  param([Parameter(Mandatory)][string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Get-R55RelativePath {
  param([string]$Root, [string]$FullName)
  $r = [IO.Path]::GetFullPath($Root)
  $rel = $FullName.Substring($r.Length).TrimStart('\', '/')
  return ($rel -replace '\\', '/')
}

function New-R55InputManifest {
  <#
    .SYNOPSIS
      对 Main 冻结的授权输入目录逐文件计算 path/sha256/bytes。
      这份清单进入任务契约；派发后 Main 必须能据此重算并比对。
  #>
  [CmdletBinding()]
  param([Parameter(Mandatory)][string]$InputRoot)

  $root = [IO.Path]::GetFullPath($InputRoot)
  if (-not (Test-Path -LiteralPath $root)) { throw "input root missing: $root" }
  if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw "input root is not a directory: $root" }

  $items = New-Object System.Collections.ArrayList
  foreach ($f in (Get-ChildItem -LiteralPath $root -Recurse -File | Sort-Object FullName)) {
    $null = $items.Add([ordered]@{
      path   = (Get-R55RelativePath -Root $root -FullName $f.FullName)
      sha256 = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
      bytes  = $f.Length
    })
  }
  $manifestSha = $null
  $sb = New-Object System.Text.StringBuilder
  foreach ($i in $items) { $null = $sb.Append($i.path + ':' + $i.sha256 + ';') }
  if ($items.Count -gt 0) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
      $manifestSha = ([System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($sb.ToString()))) -replace '-', '')
    } finally { $sha.Dispose() }
  }
  return [pscustomobject]@{
    inputRoot       = $root
    fileCount       = $items.Count
    manifestSha256  = $manifestSha
    files           = @($items)
  }
}

function New-R55TaskContract {
  <#
    .SYNOPSIS
      由 Main 在派发前生成任务契约并落盘，返回契约对象与 SHA256。
    .DESCRIPTION
      acceptance.checks 是 Main 自己定义的机械检查项；Worker 既看不到这些期望值的
      修改权，也没有任何途径去覆写它们——契约在派发前已冻结并记录 SHA256。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$ContractPath,
    [Parameter(Mandatory)][string]$TaskId,
    [Parameter(Mandatory)][string]$RunId,
    [Parameter(Mandatory)][string]$Objective,
    [Parameter(Mandatory)][string]$InputRoot,
    [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Checks,
    [string]$OutputSchemaRef = '',
    [string[]]$RequiredOutputFields = @(),
    [string]$SplitDecision = 'SINGLE_WORKER',
    [string]$ParentTaskId = '',
    [Parameter(Mandatory)]$NowUtc
  )

  if ($Checks.Count -eq 0) { throw 'contract must declare at least one acceptance check' }
  foreach ($c in $Checks) {
    if (-not $c.id) { throw 'every acceptance check needs an id' }
    if (-not $c.kind) { throw ("acceptance check '{0}' has no kind" -f $c.id) }
  }

  $manifest = New-R55InputManifest -InputRoot $InputRoot
  $contract = [ordered]@{
    schema                = $script:R55ContractSchema
    taskId                = $TaskId
    runId                 = $RunId
    parentTaskId          = $ParentTaskId
    splitDecision         = $SplitDecision
    objective             = $Objective
    createdUtc            = (Get-R55Now $NowUtc).ToUniversalTime().ToString('o')
    inputRoot             = $manifest.inputRoot
    inputFileCount        = $manifest.fileCount
    inputManifestSha256   = $manifest.manifestSha256
    inputs                = @($manifest.files)
    outputSchemaRef       = $OutputSchemaRef
    requiredOutputFields  = @($RequiredOutputFields)
    acceptance            = [ordered]@{ checks = @($Checks) }
  }

  $full = [IO.Path]::GetFullPath($ContractPath)
  $dir = Split-Path -Parent $full
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $json = $contract | ConvertTo-Json -Depth 12
  # 契约字节必须稳定：固定 UTF-8(无 BOM)、固定换行，才能让 SHA256 可复算。
  $json = $json -replace "`r`n", "`n"
  [IO.File]::WriteAllText($full, $json, (New-Object System.Text.UTF8Encoding($false)))
  $sha = Get-R55FileSha256 -Path $full

  return [pscustomobject]@{
    contractPath    = $full
    contractSha256  = $sha
    contractBytes   = (Get-Item -LiteralPath $full).Length
    contract        = $contract
  }
}

function Assert-R55ContractHash {
  <#
    .SYNOPSIS
      验收前强制校验契约哈希。不符即抛错——这是证据完整性失败，不是业务 REJECTED。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$ContractPath,
    [Parameter(Mandatory)][string]$ExpectedSha256
  )
  if (-not (Test-Path -LiteralPath $ContractPath)) { throw "contract missing: $ContractPath" }
  if ([string]::IsNullOrWhiteSpace($ExpectedSha256)) { throw 'contract sha256 must be supplied by Main; refusing unbound acceptance' }
  $actual = Get-R55FileSha256 -Path $ContractPath
  if ($actual -ne $ExpectedSha256.ToUpperInvariant()) {
    throw ("contract hash mismatch: expected {0} actual {1} path {2} (contract was modified after dispatch)" -f $ExpectedSha256, $actual, $ContractPath)
  }
  return $actual
}

function Get-R55FieldValue {
  <#
    .SYNOPSIS
      按点号路径取值；缺失返回 $null 并置 Present=$false（StrictMode 安全）。
  #>
  param($Object, [string]$Path)
  $cur = $Object
  $present = $true
  if ($Object -eq $null) { return [pscustomobject]@{ present = $false; value = $null } }
  foreach ($seg in ($Path -split '\.')) {
    if ($null -eq $cur) { $present = $false; break }
    $prop = $cur.PSObject.Properties[$seg]
    if (-not $prop) { $present = $false; break }
    $cur = $prop.Value
  }
  return [pscustomobject]@{ present = $present; value = $cur }
}

function Invoke-R55ContractAcceptance {
  <#
    .SYNOPSIS
      Main 侧独立验收：期望值只来自已冻结的契约，不接受任何调用方覆写。
    .PARAMETER ContractPath
      派发前生成的 task contract。
    .PARAMETER ContractSha256
      派发前记录的契约哈希；不符即抛错。
    .PARAMETER DeliveryPath
      Main 从 Worker stdout 收集并落盘的结构化交付物 JSON。
    .OUTPUTS
      pscustomobject: mainVerdict / checks / reason / contractSha256 / deliverySha256
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$ContractPath,
    [Parameter(Mandatory)][string]$ContractSha256,
    [Parameter(Mandatory)][string]$DeliveryPath,
    [Parameter(Mandatory)]$NowUtc
  )

  # 1) 契约完整性：不可协商，失败即抛错。
  $contractSha = Assert-R55ContractHash -ContractPath $ContractPath -ExpectedSha256 $ContractSha256
  $contract = ([System.IO.File]::ReadAllText($ContractPath,[System.Text.Encoding]::UTF8) | ConvertFrom-Json)

  $checks = New-Object System.Collections.ArrayList
  $add = {
    param([string]$id, [string]$state, [string]$expected, [string]$actual, [string]$detail)
    $null = $checks.Add([ordered]@{
      check    = $id
      state    = $state
      expected = $expected
      actual   = $actual
      detail   = $detail
    })
  }

  # 2) 交付物可解析性。
  $delivery = $null
  $deliverySha = Get-R55FileSha256 -Path $DeliveryPath
  if (-not (Test-Path -LiteralPath $DeliveryPath)) {
    & $add 'delivery.exists' 'FAIL' 'file present' 'missing' $DeliveryPath
    return (New-R55AcceptanceResult -Checks $checks -ContractSha $contractSha -DeliverySha $deliverySha -NowUtc $NowUtc -ContractPath $ContractPath -DeliveryPath $DeliveryPath)
  }
  & $add 'delivery.exists' 'PASS' 'file present' 'present' $DeliveryPath
  try { $delivery = ([System.IO.File]::ReadAllText($DeliveryPath,[System.Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { $delivery = $null }
  if ($null -eq $delivery) {
    & $add 'delivery.parsable' 'FAIL' 'valid json' 'unparsable' $DeliveryPath
    return (New-R55AcceptanceResult -Checks $checks -ContractSha $contractSha -DeliverySha $deliverySha -NowUtc $NowUtc -ContractPath $ContractPath -DeliveryPath $DeliveryPath)
  }
  & $add 'delivery.parsable' 'PASS' 'valid json' 'parsed' 'ok'

  # 3) 输入快照未被改动：Main 自己重算，不采信 Worker 自报。
  $actualManifest = New-R55InputManifest -InputRoot $contract.inputRoot
  $manifestOk = ([string]$actualManifest.manifestSha256 -eq [string]$contract.inputManifestSha256)
  & $add 'input.manifestUnchanged' $(if ($manifestOk) { 'PASS' } else { 'FAIL' }) ([string]$contract.inputManifestSha256) ([string]$actualManifest.manifestSha256) ('files=' + $actualManifest.fileCount)

  # 4) 契约声明的每一项检查，逐项记录 expected/actual/state。
  foreach ($c in @($contract.acceptance.checks)) {
    $kind = [string]$c.kind
    $id = [string]$c.id
    $field = if ($c.PSObject.Properties['field']) { [string]$c.field } else { '' }

    switch ($kind) {
      'jsonFieldEquals' {
        $exp = [string]$c.value
        $f = Get-R55FieldValue -Object $delivery -Path $field
        $act = if ($f.present) { [string]$f.value } else { '<missing>' }
        $ok = ($f.present -and $act -eq $exp)
        & $add $id $(if ($ok) { 'PASS' } else { 'FAIL' }) ($field + '=' + $exp) ($field + '=' + $act) 'exact match required'
      }
      'jsonFieldIn' {
        $allowed = @($c.values | ForEach-Object { [string]$_ })
        $f = Get-R55FieldValue -Object $delivery -Path $field
        $act = if ($f.present) { [string]$f.value } else { '<missing>' }
        $ok = ($f.present -and ($allowed -contains $act))
        & $add $id $(if ($ok) { 'PASS' } else { 'FAIL' }) ($field + ' in [' + ($allowed -join ',') + ']') ($field + '=' + $act) 'closed set required'
      }
      'jsonFieldNonEmpty' {
        $f = Get-R55FieldValue -Object $delivery -Path $field
        $act = if ($f.present) { [string]$f.value } else { '<missing>' }
        $ok = ($f.present -and -not [string]::IsNullOrWhiteSpace($act))
        & $add $id $(if ($ok) { 'PASS' } else { 'FAIL' }) ($field + ' non-empty') ($field + '=' + $act) 'must not be blank'
      }
      'jsonArrayMinLength' {
        $min = [int]$c.min
        $f = Get-R55FieldValue -Object $delivery -Path $field
        # 强转 [object[]]：单元素解包成裸对象、空数组被 , 包成 [ @() ] 的坑都要避开；
        # 只有显式 [object[]] 转换能同时正确处理单元素/空/多元素三种情形的 .Count。
        $arr = [object[]]@()
        if ($f.present -and $null -ne $f.value) { $arr = [object[]]@($f.value) }
        $act = [string]$arr.Count
        $ok = ($f.present -and $arr.Count -ge $min)
        & $add $id $(if ($ok) { 'PASS' } else { 'FAIL' }) ($field + ' count>=' + $min) ($field + ' count=' + $act) 'minimum items required'
      }
      'jsonFieldMatchesRegex' {
        $pattern = [string]$c.pattern
        $f = Get-R55FieldValue -Object $delivery -Path $field
        $act = if ($f.present) { [string]$f.value } else { '<missing>' }
        $ok = ($f.present -and ($act -match $pattern))
        & $add $id $(if ($ok) { 'PASS' } else { 'FAIL' }) ($field + ' ~ ' + $pattern) ($field + '=' + $act) 'pattern required'
      }
      'jsonPathsSubsetOfInputs' {
        # 调查类任务的核心防伪造检查：Worker 声称的证据路径必须落在授权输入内。
        $f = Get-R55FieldValue -Object $delivery -Path $field
        $claimedRaw = if ($f.present -and $null -ne $f.value) { @($f.value) } else { @() }
        $claimedCount = 0
        foreach ($x in $claimedRaw) { $claimedCount++ }
        $allowedSet = New-Object System.Collections.Generic.HashSet[string]
        foreach ($i in @($contract.inputs)) { $null = $allowedSet.Add(([string]$i.path).ToLowerInvariant()) }
        $rootFull = [IO.Path]::GetFullPath([string]$contract.inputRoot)
        $bad = New-Object System.Collections.ArrayList
        foreach ($p in $claimedRaw) {
          $s = [string]$p
          if ([string]::IsNullOrWhiteSpace($s)) { $null = $bad.Add('<blank>'); continue }
          $norm = ($s -replace '\\', '/')
          $okOne = $false
          if ($allowedSet.Contains($norm.ToLowerInvariant())) { $okOne = $true }
          elseif ([IO.Path]::IsPathRooted($s)) {
            try {
              $full = [IO.Path]::GetFullPath($s)
              if ($full.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) {
                $rel = (Get-R55RelativePath -Root $rootFull -FullName $full)
                if ($allowedSet.Contains($rel.ToLowerInvariant())) { $okOne = $true }
              }
            } catch { $okOne = $false }
          }
          if (-not $okOne) { $null = $bad.Add($s) }
        }
        $badCount = 0
        foreach ($x in $bad) { $badCount++ }
        $state = if ($badCount -eq 0 -and $claimedCount -gt 0) { 'PASS' } else { 'FAIL' }
        $badSample = (@($bad) | Select-Object -First 3) -join ','
        & $add $id $state ('all claimed paths inside authorized input snapshot') ('claims=' + $claimedCount + ' outside=' + $badCount + ' ' + $badSample) 'fabricated evidence paths are rejected'
      }
      'jsonArrayOfObjectsRequireFields' {
        $required = @($c.fields | ForEach-Object { [string]$_ })
        $min = if ($c.PSObject.Properties['min']) { [int]$c.min } else { 0 }
        $f = Get-R55FieldValue -Object $delivery -Path $field
        $arr = if ($f.present -and $null -ne $f.value) { @($f.value) } else { @() }
        $arrCount = 0
        foreach ($x in $arr) { $arrCount++ }
        $badItems = 0
        foreach ($item in $arr) {
          foreach ($rf in $required) {
            $fp = Get-R55FieldValue -Object $item -Path $rf
            if (-not $fp.present -or [string]::IsNullOrWhiteSpace([string]$fp.value)) { $badItems++; break }
          }
        }
        $ok = ($arrCount -ge $min -and $badItems -eq 0)
        & $add $id $(if ($ok) { 'PASS' } else { 'FAIL' }) ($field + ' items>=' + $min + ' each has [' + ($required -join ',') + ']') ($field + ' items=' + $arrCount + ' invalid=' + $badItems) 'structured findings must be complete'
      }
      default {
        & $add $id 'FAIL' 'known check kind' ('unknown kind: ' + $kind) 'contract declares an unsupported check kind'
      }
    }
  }

  return (New-R55AcceptanceResult -Checks $checks -ContractSha $contractSha -DeliverySha $deliverySha -NowUtc $NowUtc -ContractPath $ContractPath -DeliveryPath $DeliveryPath)
}

function New-R55AcceptanceResult {
  param($Checks, [string]$ContractSha, [string]$DeliverySha, $NowUtc, [string]$ContractPath, [string]$DeliveryPath)
  $failed = @($Checks | Where-Object { $_.state -eq 'FAIL' })
  $verdict = 'ACCEPTED'
  $reason = ''
  if ($failed.Count -gt 0) {
    # 只要有一项无法判定（期望值/证据缺失），就不能判 ACCEPTED，也不能含糊成 REJECTED。
    $verdict = 'REJECTED'
    $reason = (($failed | ForEach-Object { $_.check + ': expected[' + $_.expected + '] actual[' + $_.actual + ']' }) -join '; ')
  }
  return [pscustomobject]@{
    schema             = $script:R55AcceptanceSchema
    contractPath       = $ContractPath
    contractSha256     = $ContractSha
    deliveryPath       = $DeliveryPath
    deliverySha256     = $DeliverySha
    checks             = @($Checks)
    checkCount         = @($Checks).Count
    failedCount        = $failed.Count
    mainVerdict        = $verdict
    reason             = $reason
    reviewedUtc        = (Get-R55Now $NowUtc).ToUniversalTime().ToString('o')
    expectationSource  = 'CONTRACT_ONLY'
  }
}

function Get-R55WorkerStatus {
  <#
    .SYNOPSIS
      只从 Worker 自己的 final 帧读取自报状态；读不到 final 就是 INCOMPLETE，绝不猜。
    .DESCRIPTION
      进程退出码为 0 但缺少 final 帧，属于协议失败，不是 COMPLETE。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$StdoutJsonlPath,
    [int]$ExitCode = 0
  )
  if (-not (Test-Path -LiteralPath $StdoutJsonlPath)) { return 'INCOMPLETE' }
  $finalText = $null
  foreach ($line in [System.IO.File]::ReadLines($StdoutJsonlPath)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    try { $o = $line | ConvertFrom-Json } catch { continue }
    if ($o.type -eq 'final') { $finalText = [string]$o.text }
  }
  if ($null -eq $finalText) { return 'INCOMPLETE' }
  $prop = $null
  try { $prop = $finalText | ConvertFrom-Json } catch { $prop = $null }
  if ($null -ne $prop) {
    $sp = $prop.PSObject.Properties['status']
    if ($sp -and -not [string]::IsNullOrWhiteSpace([string]$sp.Value)) { return ([string]$sp.Value).ToUpperInvariant() }
  }
  if ($finalText -match '"status"\s*:\s*"([A-Za-z_]+)"') { return $Matches[1].ToUpperInvariant() }
  return 'INCOMPLETE'
}

function New-R55TaskRecord {
  <#
    .SYNOPSIS
      workerStatus / mainVerdict / integrationStatus 三态分别落盘，互不覆盖。
    .DESCRIPTION
      硬约束：REJECTED 必须给原因；REJECTED / INSUFFICIENT_EVIDENCE 不得标记 MERGED。
      Worker 自报 COMPLETE 不会、也不能让 mainVerdict 变成 ACCEPTED —— 二者是两条独立输入。
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$TaskId,
    [Parameter(Mandatory)][string]$RunId,
    [Parameter(Mandatory)][string]$WorkerStatus,
    [Parameter(Mandatory)][string]$MainVerdict,
    [Parameter(Mandatory)][string]$IntegrationStatus,
    [string]$RejectReason = '',
    [string]$WorkerFinalPath = '',
    [string]$WorkerStdoutPath = '',
    [string]$ContractPath = '',
    [string]$ContractSha256 = '',
    [string]$AcceptancePath = '',
    [Parameter(Mandatory)]$NowUtc
  )
  if ($script:R55WorkerStatuses -notcontains $WorkerStatus) { throw "invalid workerStatus: $WorkerStatus" }
  if ($script:R55MainVerdicts -notcontains $MainVerdict) { throw "invalid mainVerdict: $MainVerdict" }
  if ($script:R55IntegrationStatuses -notcontains $IntegrationStatus) { throw "invalid integrationStatus: $IntegrationStatus" }
  if ($MainVerdict -eq 'REJECTED' -and [string]::IsNullOrWhiteSpace($RejectReason)) { throw 'REJECTED requires a non-empty reason' }
  if ($MainVerdict -ne 'ACCEPTED' -and $IntegrationStatus -eq 'MERGED') { throw ('a {0} deliverable must not be MERGED' -f $MainVerdict) }

  return [ordered]@{
    schema            = $script:R55RecordSchema
    taskId            = $TaskId
    runId             = $RunId
    workerStatus      = $WorkerStatus
    mainVerdict       = $MainVerdict
    integrationStatus = $IntegrationStatus
    rejectReason      = $RejectReason
    workerFinalPath   = $WorkerFinalPath
    workerStdoutPath  = $WorkerStdoutPath
    contractPath      = $ContractPath
    contractSha256    = $ContractSha256
    acceptancePath    = $AcceptancePath
    decidedUtc        = (Get-R55Now $NowUtc).ToUniversalTime().ToString('o')
  }
}

Export-ModuleMember -Function New-R55InputManifest, New-R55TaskContract, Assert-R55ContractHash,
  Invoke-R55ContractAcceptance, New-R55TaskRecord, Get-R55WorkerStatus, Get-R55FileSha256,
  Get-R55FieldValue, Get-R55Now
