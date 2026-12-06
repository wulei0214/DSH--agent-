#requires -Version 5.1
<#
  R54 冻结包构建器。

  硬口径：所有 SHA256 都按 **Git 入库字节（blob 原始字节）** 计算，不按工作区字节。
  做法：用 git cat-file blob 逐文件导出 HEAD blob（不做 smudge/eol 转换），
  对导出副本计算哈希；包内文件即这些 blob 字节，保证包内自洽。
  R53 的教训：按工作区 CRLF 生成的清单在干净 clone 里 210/323 条失配。
  另外：.gitattributes 只对 md/txt/json/jsonl 声明 eol=lf，checkout-index
  会对 psm1/ps1/yml 等输出 CRLF，不能用 checkout-index 生成「入库字节」清单。

  产物（全部在包根内，除锚文件）：
    <PackageRoot>/SHA256SUMS          path<TAB>sha256，路径为包根相对
    <PackageRoot>/EVIDENCE-INDEX.md   证据索引
    <PackageRoot>/PACKAGE-MANIFEST.txt 清单（path/sha256/bytes/mode）
  <AnchorPath>                        清单自身的 SHA256（包外，自锚定）
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$RepoRoot,
  [Parameter(Mandatory)][string]$RelativeRoot,
  [Parameter(Mandatory)][string]$PackageRoot,
  [Parameter(Mandatory)][string]$AnchorPath
)

$ErrorActionPreference = 'Stop'
$repoFull = [System.IO.Path]::GetFullPath($RepoRoot)
$relNorm = $RelativeRoot -replace '\\', '/'
$pkgFull = [System.IO.Path]::GetFullPath($PackageRoot)

# ---------- 1) 用 git cat-file blob 导出入库字节到临时目录
# 关键修正：git checkout-index 会应用 smudge/eol 转换，对未被 .gitattributes 声明
# eol=lf 的文件（.ps1/.psm1/.yml/.pid/.log 等）输出的是工作区 CRLF 字节，不是入库 blob 字节。
# 本仓库 .gitattributes 只对 *.md/*.txt/*.json/*.jsonl 声明 eol=lf，因此必须用
# git cat-file blob 逐文件取原始 blob 字节，才能让 hashBasis 名实相符。
$stage = Join-Path $env:TEMP ('r54-stage-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $stage | Out-Null
Push-Location $repoFull
try {
  # -z 输出 NUL 分隔的原始路径：默认模式会把中文/特殊字符路径加引号并转义
  # （如 "\346\226\207..."），导致后续 Test-Path / cat-file 全部失败。
  $psiLs = New-Object System.Diagnostics.ProcessStartInfo
  $psiLs.FileName = 'git'
  $psiLs.Arguments = 'ls-tree -r -z --name-only HEAD -- ' + $relNorm
  $psiLs.WorkingDirectory = $repoFull
  $psiLs.RedirectStandardOutput = $true
  $psiLs.UseShellExecute = $false
  $psiLs.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
  $procLs = [System.Diagnostics.Process]::Start($psiLs)
  $rawOut = $procLs.StandardOutput.ReadToEnd()
  $procLs.WaitForExit()
  if ($procLs.ExitCode -ne 0) { throw 'git ls-tree failed' }
  $tracked = $rawOut -split "`0" | Where-Object { $_ -ne '' }
  if (-not $tracked -or $tracked.Count -eq 0) { throw 'no tracked files under relative root' }
  $count = 0
  foreach ($path in $tracked) {
    if ([string]::IsNullOrWhiteSpace($path)) { continue }
    $dest = Join-Path $stage ($path -replace '/', '\')
    $destDir = Split-Path -Parent $dest
    if ($destDir -and -not (Test-Path -LiteralPath $destDir)) {
      New-Item -ItemType Directory -Force -Path $destDir | Out-Null
    }
    # 用 .NET 直接调用 git 并捕获 stdout 原始字节，避免 PowerShell 文本管道的编码/换行改写。
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'git'
    $psi.Arguments = 'cat-file blob HEAD:' + $path
    $psi.WorkingDirectory = $repoFull
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $proc = [System.Diagnostics.Process]::Start($psi)
    $ms = New-Object System.IO.MemoryStream
    $proc.StandardOutput.BaseStream.CopyTo($ms)
    $errText = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()
    if ($proc.ExitCode -ne 0) { throw ("git cat-file failed for {0}: {1}" -f $path, $errText) }
    [System.IO.File]::WriteAllBytes($dest, $ms.ToArray())
    $ms.Dispose()
    $count++
  }
  if ($count -eq 0) { throw 'no tracked files exported' }
} finally { Pop-Location }

$stagedRoot = Join-Path $stage ($relNorm -replace '/', '\')
if (-not (Test-Path -LiteralPath $stagedRoot)) { throw "staged root missing: $stagedRoot" }

# ---------- 2) 计算入库字节哈希（包根相对路径）
function Get-Entry {
  param([string]$RelPath, [string]$PhysicalPath, [string]$Mode)
  $sha = (Get-FileHash -LiteralPath $PhysicalPath -Algorithm SHA256).Hash
  $bytes = (Get-Item -LiteralPath $PhysicalPath).Length
  return [ordered]@{ path = $RelPath; sha256 = $sha; bytes = $bytes; mode = $Mode }
}

$entries = New-Object System.Collections.ArrayList
# 排除规则：以下内容不是交付物，纳入清单会让包膨胀且不可复现。
#   reviewer-run*/pkgcopy*、pkg-copy、pkg-clean：复核者复制整包做只读测试的临时副本；
#   reviewer-run*/repro*、gitblob：复核者复现用的中间目录。
# 不排除会导致「本地构建」与「干净克隆重建」条数不同（实测 288 vs 538），清单失去可复现性。
$skipPattern = '(^|/)(pkgcopy[^/]*|pkg-copy|pkg-clean|repro[0-9]*|gitblob)(/|$)'
foreach ($f in (Get-ChildItem -LiteralPath $stagedRoot -Recurse -File | Sort-Object FullName)) {
  $rel = $f.FullName.Substring($stagedRoot.Length).TrimStart('\', '/') -replace '\\', '/'
  if ($rel -match $skipPattern) { continue }
  $mode = if ($f.Extension -eq '.ps1' -or $f.Extension -eq '.psm1' -or $f.Extension -eq '.cjs') { 'RUNNABLE' } else { 'STATIC_REVIEW_ONLY' }
  $null = $entries.Add((Get-Entry -RelPath $rel -PhysicalPath $f.FullName -Mode $mode))
}
if ($entries.Count -eq 0) { throw 'all files excluded; check skipPattern' }

# ---------- 3) 同步内容到包根
# 包内文件必须与清单哈希口径完全一致（都是 blob 字节），否则包无法自证。
# stage 目录里已经是 blob 字节（无 eol 转换），原样复制即可。
if (Test-Path -LiteralPath $pkgFull) { Remove-Item -LiteralPath $pkgFull -Recurse -Force }
New-Item -ItemType Directory -Force -Path $pkgFull | Out-Null
foreach ($f in (Get-ChildItem -LiteralPath $stagedRoot -Recurse -File)) {
  $rel = $f.FullName.Substring($stagedRoot.Length).TrimStart('\', '/')
  $dst = Join-Path $pkgFull $rel
  $dstDir = Split-Path -Parent $dst
  if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
  Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
}

# ---------- 4) SHA256SUMS（包根相对，TAB 分隔）
$sumsPath = Join-Path $pkgFull 'SHA256SUMS'
$lines = foreach ($e in $entries) { ($e.sha256 + "`t" + $e.path) }
Set-Content -LiteralPath $sumsPath -Value $lines -Encoding UTF8 -NoNewline:$false

# ---------- 5) PACKAGE-MANIFEST.txt（不含自身）
$manifestPath = Join-Path $pkgFull 'PACKAGE-MANIFEST.txt'
$man = [ordered]@{
  schema       = 'r54.package-manifest/1'
  builtUtc     = (Get-Date).ToUniversalTime().ToString('o')
  repoRoot     = $repoFull
  relativeRoot = $relNorm
  hashBasis    = 'GIT_COMMITTED_BLOB_RAW'
  hashMethod   = 'git cat-file blob HEAD:<path> captured as raw bytes (no smudge/eol conversion), then Get-FileHash'
  pathBase     = 'PACKAGE_ROOT_RELATIVE'
  entryCount   = $entries.Count
  entries      = @($entries)
  excludes     = @('PACKAGE-MANIFEST.txt','SHA256SUMS','EVIDENCE-INDEX.md')
  anchorNote   = 'this manifest itself is anchored outside the package; its SHA256 is written to the anchor file'
}
$man | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $manifestPath -Encoding UTF8

# ---------- 6) 包外锚定
$manifestSha = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash
$anchorFull = [System.IO.Path]::GetFullPath($AnchorPath)
$anchorDir = Split-Path -Parent $anchorFull
if ($anchorDir -and -not (Test-Path -LiteralPath $anchorDir)) { New-Item -ItemType Directory -Force -Path $anchorDir | Out-Null }
Set-Content -LiteralPath $anchorFull -Value ($manifestSha + '  ' + (Split-Path -Leaf $manifestPath)) -Encoding UTF8

# ---------- 7) 自检：用包根文件重算，与清单比对必须全等
$verifyOk = 0; $verifyBad = New-Object System.Collections.ArrayList
foreach ($e in $entries) {
  $p = Join-Path $pkgFull ($e.path -replace '/', '\')
  if (-not (Test-Path -LiteralPath $p)) { $null = $verifyBad.Add($e.path + ' MISSING'); continue }
  # 清单存的是入库字节哈希；校验时把包内文件也按入库形态（LF）比较：
  # 包内容本身是从 stage 复制的，已是 LF 字节，因此可直接比对。
  $actual = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
  if ($actual -eq $e.sha256) { $verifyOk++ } else { $null = $verifyBad.Add($e.path + ' HASH') }
}

Remove-Item -LiteralPath $stage -Recurse -Force

Write-Output ('PKG entries=' + $entries.Count + ' verified=' + $verifyOk + ' bad=' + $verifyBad.Count)
Write-Output ('PKG manifestSha=' + $manifestSha)
Write-Output ('PKG anchor=' + $anchorFull)
Write-Output ('PKG packageRoot=' + $pkgFull)
if ($verifyBad.Count -gt 0) {
  Write-Output ('BAD: ' + (($verifyBad | Select-Object -First 10) -join '; '))
  exit 1
}
exit 0