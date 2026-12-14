# Checks the winget manifests of a published release the way winget-pkgs does,
# before they are submitted: writes them from the templates (manifest.py),
# runs `winget validate` on them, then installs and removes Lorenz with
# `winget install --manifest`. Needs winget, Python and administrator rights
# (local manifests are an administrator setting); run from the repository root:
#   pwsh packaging\winget\test-manifest.ps1 1.2.5
param([Parameter(Mandatory)][string]$Version)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
function Assert-Exit([string]$What) {
    if ($LASTEXITCODE -ne 0) { throw "$What failed with exit code $LASTEXITCODE" }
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

winget --version
Assert-Exit 'winget'
winget validate --manifest $manifests --disable-interactivity
Assert-Exit 'winget validate'

winget settings --enable LocalManifestFiles
Assert-Exit 'winget settings'
winget install --manifest $manifests --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
Assert-Exit 'winget install'
$program = Join-Path $env:LOCALAPPDATA 'Programs\Lorenz\lorenz.exe'
if (-not (Test-Path $program)) { throw "winget install left no $program" }
$installed = (& $program --version) -join ' '
if ($installed -notmatch [regex]::Escape($Version)) { throw "installed '$installed', expected $Version" }
Write-Host "winget installed: $installed"
# The uninstall entry is how winget recognises the package afterwards.
$entry = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{3EA054E1-2E93-4DDD-8519-122020F8DE05}_is1'
if ($entry.DisplayVersion -ne $Version) { throw "the uninstall entry says $($entry.DisplayVersion), expected $Version" }
winget uninstall --manifest $manifests --silent --disable-interactivity
Assert-Exit 'winget uninstall'
if (Test-Path $program) { throw "winget uninstall left $program" }
Write-Host "The manifests of $Version pass winget validate, install and uninstall."
