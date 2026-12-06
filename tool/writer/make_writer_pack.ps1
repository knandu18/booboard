# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds the dev-signed BooBoard writing-help pack (writer-qwen35-2b.boopack, Qwen3.5 2B Q4_K_M) on the PC.
# (Until 1.9.0 the pack was writer-qwen35-0-8b with Qwen3.5 0.8B Q4_0; the 2B model fixes clearly more in the
# 2026-12-02 tests, see .design/writer-test/report4.txt.)
# Everything is local: no downloads. Needs the pinned GGUF (see README.md).
#
#   powershell -ExecutionPolicy Bypass -File tool\writer\make_writer_pack.ps1
#   powershell -ExecutionPolicy Bypass -File tool\writer\make_writer_pack.ps1 -LicenseFile C:\path\LICENSE.txt
#
# Steps: 1) check the GGUF against SOURCES.txt  2) staging folder  3) sign with the DEV key and verify.
# The release pack key is never used: -KeyPath is refused if it points into a "release" folder.
param(
  [string]$WriterDir = (Join-Path $env:USERPROFILE '.booboard\packs\download\writer'),
  [string]$ModelFile = 'Qwen3.5-2B-Q4_K_M.gguf',
  [string]$KeyPath = (Join-Path $env:USERPROFILE '.booboard\keys\pack-dev.pem'),
  [string]$StagingDir = (Join-Path $env:USERPROFILE '.booboard\packs\staging\writer-qwen35-2b'),
  [string]$OutPack = (Join-Path $env:USERPROFILE '.booboard\packs\signed\dev-signed\writer-qwen35-2b.boopack'),
  [string]$LicenseFile = (Join-Path $PSScriptRoot 'pack-files/LICENSE.txt')
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Assert-Exit([string]$what) {
  if ($LASTEXITCODE -ne 0) { throw "$what failed (exit code $LASTEXITCODE)" }
}

if ($KeyPath -match '(?i)[\\/]release([\\/]|$)') { throw 'Refusing to use a key from a release folder. This script signs with the DEV key only.' }
if ($StagingDir -match '(?i)[\\/]release([\\/]|$)' -or $OutPack -match '(?i)[\\/]release([\\/]|$)') { throw 'Refusing to write into a release folder. This script is for dev-signed test packs.' }

$model = Join-Path $WriterDir $ModelFile
$sources = Join-Path $WriterDir 'SOURCES.txt'
foreach ($p in @($model, $sources, $KeyPath)) { if (-not (Test-Path -LiteralPath $p)) { throw "not found: $p" } }

# --- 1. check the GGUF against SOURCES.txt ----------------------------------------------------------------------
# A line is: <repo>@<revision> <file name> sha256=<64 hex>
$line = Get-Content -LiteralPath $sources | Where-Object { $_ -match ('\s' + [regex]::Escape($ModelFile) + '\s') } | Select-Object -First 1
if (-not $line) { throw "no line for $ModelFile in $sources" }
if ($line -notmatch '^(?<repo>\S+)@(?<rev>[0-9a-f]{7,40})\s+\S+\s+sha256=(?<sha>[0-9a-f]{64})\s*$') { throw "cannot read this SOURCES.txt line for ${ModelFile}" }
$sourceRepo = $Matches['repo']
$sourceRev = $Matches['rev']
$expected = $Matches['sha']
Write-Host "== check $ModelFile against SOURCES.txt ($sourceRepo@$($sourceRev.Substring(0, 7)))"
$actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $model).Hash.ToLower()
if ($actual -ne $expected) { throw "sha256 mismatch for ${ModelFile}: expected $expected, got $actual" }
Write-Host "sha256 ok: $actual"

# --- 2. staging folder ------------------------------------------------------------------------------------------
Write-Host "== staging $StagingDir"
if (Test-Path -LiteralPath $StagingDir) { Remove-Item -Recurse -Force -LiteralPath $StagingDir }
New-Item -ItemType Directory -Force $StagingDir | Out-Null
Copy-Item -LiteralPath $model -Destination (Join-Path $StagingDir 'model.gguf')

# The pack's own description (read by the :writer helper and by writerInfo). Keys: see WriterPack.kt.
$writerJson = '{"model":"model.gguf","template":"chatml_nothink","bos":"","name":"Qwen3.5 2B","threads":4,"context":2048}'
[IO.File]::WriteAllText((Join-Path $StagingDir 'writer.json'), $writerJson + "`n", (New-Object Text.UTF8Encoding($false)))

if ($LicenseFile) {
  Copy-Item -LiteralPath $LicenseFile -Destination (Join-Path $StagingDir 'LICENSE.txt')
} else {
  $text = @"
*** PLACEHOLDER: the full licence text is still to be added before release. ***

Model:   Qwen3.5 2B (Qwen team, Alibaba Cloud), GGUF Q4_K_M conversion.
         Licence: Apache-2.0.
Source:  $sourceRepo at revision $sourceRev ($ModelFile).

Full licence text to be added before release.
"@
  Set-Content -LiteralPath (Join-Path $StagingDir 'LICENSE.txt') -Value $text -Encoding ASCII
}

# --- 3. sign with the DEV key and verify ------------------------------------------------------------------------
Write-Host "== sign (dev key) -> $OutPack"
New-Item -ItemType Directory -Force (Split-Path $OutPack) | Out-Null
Push-Location $repo
try {
  & dart run tool/make_pack.dart --dir $StagingDir --id writer-qwen35-2b --kind writer `
    --name 'Writing help (Qwen3.5 2B)' --languages en --engine llama-cpp-gguf --license Apache-2.0 `
    --version 1 --key $KeyPath --out $OutPack
  Assert-Exit 'make_pack'
  $pub = Join-Path ([IO.Path]::GetTempPath()) ('boopack-dev-pub-' + [Guid]::NewGuid().ToString('N') + '.pem')
  try {
    & openssl pkey -in $KeyPath -pubout -out $pub
    Assert-Exit 'openssl pubout'
    & dart run tool/make_pack.dart --verify $OutPack --pubkey $pub
    Assert-Exit 'pack verify'
  } finally {
    Remove-Item -Force -ErrorAction SilentlyContinue $pub
  }
} finally {
  Pop-Location
}

$info = Get-Item -LiteralPath $OutPack
$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $OutPack).Hash.ToLower()
Write-Host ''
Write-Host "pack:   $($info.FullName)"
Write-Host "size:   $($info.Length) bytes"
Write-Host "sha256: $hash"
