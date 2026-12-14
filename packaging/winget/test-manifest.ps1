# Checks the winget manifests of a published release with winget itself,
# before they are submitted: writes them from the templates (manifest.py) with
# the checksum of the published installer, and runs `winget validate` on them.
# Needs Python and a winget at least as recent as the manifest schema: an older
# one cannot check it. -UpdateWinget installs the latest winget first (CI
# runners ship an old one). From the repository root:
#   pwsh packaging\winget\test-manifest.ps1 1.2.5
# `winget install --manifest` is left out: on the hosted runner it never
# returns after "Starting package install" (tried on 2026-12-14 with winget
# 1.30.320, no setup process left running), while the same silent install
# passes in a clean container (packaging\windows\test-clean-install.ps1).
param([Parameter(Mandatory)][string]$Version, [switch]$UpdateWinget)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
function Assert-Exit([string]$What) {
    if ($LASTEXITCODE -ne 0) { throw "$What failed with exit code $LASTEXITCODE" }
}
# winget with a time limit: a step that waits for an answer must fail, not hang.
function Invoke-Winget([int]$Seconds, [string[]]$Arguments) {
    Write-Host "> winget $Arguments"
    $log = Join-Path $work 'winget.log'
    $process = Start-Process winget -ArgumentList $Arguments -PassThru -NoNewWindow -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $null = $process.Handle   # keeps ExitCode readable after the exit
    $finished = $process.WaitForExit($Seconds * 1000)
    if (-not $finished) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
    Get-Content $log, "$log.err" -ErrorAction SilentlyContinue | Where-Object { $_ -match '\S' -and $_ -notmatch '^[\s\-\\|/█▒]+$' } | Write-Host
    if (-not $finished) { throw "winget $($Arguments[0]) was still running after $Seconds seconds" }
    if ($process.ExitCode -ne 0) { throw "winget $($Arguments[0]) failed with exit code $($process.ExitCode)" }
}

$work = Join-Path ([IO.Path]::GetTempPath()) "lorenz-winget-$Version"
Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
New-Item -ItemType Directory $work | Out-Null
$installer = Join-Path $work 'Lorenz-Setup-x64.exe'
Invoke-WebRequest "https://github.com/Chaos-Tic/Lorenz/releases/download/v$Version/Lorenz-Setup-x64.exe" -OutFile $installer
$sha256 = (Get-FileHash $installer -Algorithm SHA256).Hash

python -m pip install --quiet --disable-pip-version-check -r packaging\winget\requirements.txt
Assert-Exit 'pip install'
$manifests = Join-Path $work 'manifests'
python packaging\winget\manifest.py render --version $Version --sha256 $sha256 --out $manifests
Assert-Exit 'manifest.py render'

if ($UpdateWinget) {
    Write-Host '> updating winget'
    Install-Module Microsoft.WinGet.Client -Force -Scope CurrentUser -Repository PSGallery
    Repair-WinGetPackageManager -Latest -Force
}
$schema = [version]((Select-String -Path packaging\winget\manifest.py -Pattern '^SCHEMA = "(.+)"$').Matches[0].Groups[1].Value)
$winget = (winget --version) -join ''
Assert-Exit 'winget'
Write-Host "winget $winget, manifest schema $schema"
if ([version]($winget -replace '^v|-.*$') -lt [version]"$($schema.Major).$($schema.Minor)") {
    throw "winget $winget is older than the manifest schema $schema"
}

Invoke-Winget 120 'validate', '--manifest', $manifests, '--disable-interactivity'
Write-Host "The manifests of $Version pass winget validate."
