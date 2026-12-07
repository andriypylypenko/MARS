<#
.SYNOPSIS
  MARS DB backup to Git: dump -> fix load order -> prove restorable -> commit -> push.

.DESCRIPTION
  1. pg_dump (plain text, no owner/privileges, fixed \restrict key, so an unchanged DB
     gives a byte-identical file and no empty commits).
  2. mars_dump_shift.py --years 0: load-order fix only (407 first, 502 by hierarchy
     level). Without it the dump does NOT restore: CHECK functions on 104/301/502/602
     read other rows that pg_dump loads later.
  3. Restore drill into a scratch DB, then compare row counts with the live DB.
     A dump that fails the drill is never committed.
  4. SHA-256 manifest of the artifacts folder (simulation documents), then the evidence
     check: every source_sha256 recorded in 301/102 must be in the manifest.
  5. git commit + push if anything changed - DB snapshot and artifacts in the same commit.

  Credentials: %APPDATA%\postgresql\pgpass.conf  (never in the repo).
  Exit code 0 = OK / nothing to do; 1 = backup failed (nothing committed);
  2 = backup committed, but the evidence check found hashes with no matching document.

.PARAMETER DropScratch
  The drill needs an empty scratch DB ($ScratchDb). It only ever holds a throwaway copy,
  but dropping it is still a DROP: the script will only do it with -DropScratch.
  Without the switch it stops if the scratch DB already exists.
#>
param(
  [string]$RepoPath    = (Resolve-Path "$PSScriptRoot\..\..").Path,
  [string]$DumpRelPath = "db\mars_full.sql",
  [string]$SchemaRelPath = "db\mars_schema.sql",
  [string]$DbName      = "mars",
  [string]$ScratchDb   = "mars_restore_test",
  [string]$PgHost      = "localhost",
  [int]   $PgPort      = 5432,
  [string]$PgUser      = "postgres",
  [string]$PgBin       = "C:\Program Files\PostgreSQL\18\bin",
  [string]$Python      = "python",
  [string]$ToolsPath   = "$PSScriptRoot\..\tools",
  [string]$ArtifactsRelPath = "artifacts",   # simulation documents (invoices, receipts, pd_*.md ...)
  [switch]$DropScratch,
  [switch]$NoPush
)

$ErrorActionPreference = "Stop"
$stamp   = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
$logDir  = Join-Path $RepoPath "backup-logs"   # add backup-logs/ to .gitignore
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$log     = Join-Path $logDir ("backup_{0}.log" -f (Get-Date -Format "yyyy-MM"))
function Log($m) { $line = "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $m"; Add-Content -Path $log -Value $line -Encoding UTF8; Write-Host $line }
function Run($exe, [string[]]$argv) {
  & $exe @argv
  if ($LASTEXITCODE -ne 0) { throw "$([IO.Path]::GetFileName($exe)) failed ($LASTEXITCODE): $($argv -join ' ')" }
}

$ext = if ($env:OS -eq "Windows_NT") { ".exe" } else { "" }
$pgDump = Join-Path $PgBin "pg_dump$ext"; $psql = Join-Path $PgBin "psql$ext"
$createdb = Join-Path $PgBin "createdb$ext"; $dropdb = Join-Path $PgBin "dropdb$ext"
$nullOut = if ($env:OS -eq "Windows_NT") { "NUL" } else { "/dev/null" }
$conn = @("-h", $PgHost, "-p", "$PgPort", "-U", $PgUser, "-w")
$tmp  = Join-Path ([IO.Path]::GetTempPath()) ("mars_raw_{0}.sql" -f (Get-Date -Format "yyyyMMddHHmmss"))
$fixed = "$tmp.fixed.sql"
$dump = Join-Path $RepoPath $DumpRelPath
$schema = Join-Path $RepoPath $SchemaRelPath
New-Item -ItemType Directory -Force -Path (Split-Path $dump) | Out-Null

try {
  Log "=== backup start: $DbName -> $dump"

  # 1. dump
  Run $pgDump ($conn + @("-d", $DbName, "--no-owner", "--no-privileges", "--restrict-key=MARS", "-f", $tmp))
  $schemaTmp = "$tmp.schema.sql"
  Run $pgDump ($conn + @("-d", $DbName, "--schema-only", "--no-owner", "--no-privileges", "--restrict-key=MARS", "-f", $schemaTmp))

  # 2. load-order fix (no date shift)
  Run $Python @("-I", (Join-Path $ToolsPath "mars_dump_shift.py"), $tmp, $fixed, "--years", "0")

  # 3. restore drill
  $exists = & $psql ($conn + @("-d", "postgres", "-tAc", "SELECT 1 FROM pg_database WHERE datname = '$ScratchDb'"))
  if ($exists -eq "1") {
    if (-not $DropScratch) { throw "Scratch DB '$ScratchDb' exists. Re-run with -DropScratch to allow dropping it." }
    Run $dropdb ($conn + @($ScratchDb))
  }
  Run $createdb ($conn + @($ScratchDb))
  Run $psql ($conn + @("-d", $ScratchDb, "-v", "ON_ERROR_STOP=1", "-q", "-o", $nullOut, "-f", $fixed))
  $counts = Join-Path $ToolsPath "counts.sql"
  $live    = & $psql ($conn + @("-d", $DbName,    "-tA", "-f", $counts)); if ($LASTEXITCODE) { throw "count query failed (live)" }
  $restored= & $psql ($conn + @("-d", $ScratchDb, "-tA", "-f", $counts)); if ($LASTEXITCODE) { throw "count query failed (scratch)" }
  $diff = Compare-Object $live $restored
  if ($diff) { throw "Restore drill: row counts differ`n$($diff | Out-String)" }
  Log "restore drill OK ($($live.Count) tables, counts identical)"
  # only a dump that passed the drill reaches the repo
  Move-Item -Force $fixed $dump
  Move-Item -Force $schemaTmp $schema

  # 4. artifact manifest: SHA-256 of every simulation document, sorted by path
  $artDir = Join-Path $RepoPath $ArtifactsRelPath
  $manifest = $null
  $paths  = @(($DumpRelPath -replace "\\","/"), ($SchemaRelPath -replace "\\","/"))
  if (Test-Path $artDir) {
    $manifest = Join-Path $artDir "MANIFEST.sha256"
    $lines = Get-ChildItem -Path $artDir -Recurse -File |
      Where-Object { $_.FullName -ne $manifest -and $_.Name -ne "README.md" -and -not $_.Name.StartsWith(".") } |
      ForEach-Object {
        $rel = [IO.Path]::GetRelativePath($artDir, $_.FullName) -replace "\\","/"
        "{0}  {1}" -f (Get-FileHash -Algorithm SHA256 -Path $_.FullName).Hash.ToLower(), $rel
      } | Sort-Object { $_.Substring(66) }
    [IO.File]::WriteAllText($manifest, (($lines -join "`n") + "`n"))
    $paths += ($ArtifactsRelPath -replace "\\","/")
    Log "artifacts: $($lines.Count) files hashed"
  }

  # evidence check: DB hashes must resolve to a document in artifacts/
  $known = @{}
  if ($manifest -and (Test-Path $manifest)) { Get-Content $manifest | ForEach-Object { if ($_.Length -ge 64) { $known[$_.Substring(0,64)] = $true } } }
  $q = "SELECT 'event ' || event_id || chr(9) || source_ref || chr(9) || source_sha256 FROM global.""301_evt_events"" WHERE source_sha256 IS NOT NULL " +
       "UNION ALL SELECT 'proposal ' || proposal_id || chr(9) || coalesce(source_ref,'') || chr(9) || source_sha256 FROM global.""102_gov_proposals"" WHERE source_sha256 IS NOT NULL"
  $refs = & $psql ($conn + @("-d", $DbName, "-tA", "-c", $q)); if ($LASTEXITCODE) { throw "evidence query failed" }
  $missing = @($refs | Where-Object { $_ -and -not $known.ContainsKey(($_ -split "`t")[2]) })
  if ($missing.Count) { Log "!!! EVIDENCE: $($missing.Count) DB hash(es) with no document in artifacts/:"; $missing | ForEach-Object { Log "    $_" } }
  else { Log "evidence check OK ($(@($refs | Where-Object { $_ }).Count) hashed references)" }

  # 5. commit + push (DB snapshot and artifacts in one commit)
  Push-Location $RepoPath
  try {
    git add -A -- $paths; if ($LASTEXITCODE) { throw "git add failed" }
    git diff --cached --quiet
    if ($LASTEXITCODE -eq 0) { Log "no change since last snapshot - nothing committed" }
    else {
      git commit -q -m "DB snapshot $stamp ($DbName)"; if ($LASTEXITCODE) { throw "git commit failed" }
      Log "committed: $(git rev-parse --short HEAD)"
      if (-not $NoPush) { git push -q; if ($LASTEXITCODE) { throw "git push failed (commit is local)" }; Log "pushed" }
    }
  } finally { Pop-Location }

  Log "=== backup done"
  if ($missing.Count) { exit 2 } else { exit 0 }
}
catch {
  Log "!!! BACKUP FAILED: $($_.Exception.Message)"
  exit 1
}
finally {
  foreach ($f in @($tmp, "$tmp.fixed.sql", "$tmp.schema.sql")) { if (Test-Path $f) { Remove-Item $f -Force } }   # own temp files only
}
