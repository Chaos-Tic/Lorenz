# Checks the winget manifests of a published release the way winget-pkgs does,
# before they are submitted: writes them from the templates (manifest.py),
# runs `winget validate` on them, then installs and removes Lorenz with
# `winget install --manifest`. Needs Python, administrator rights (local
# manifests are an administrator setting) and a winget at least as recent as
# the manifest schema: an older one cannot check it. -UpdateWinget installs
# the latest winget first (CI runners ship an old one). From the repository root:
#   pwsh packaging\winget\test-manifest.ps1 1.2.5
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
    if (-not $finished) {
        # What is it waiting for: the programs it started, and the installer's own log.
        Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'lorenz|setup|\.tmp$|winget|WindowsPackageManager|AppInstaller' } |
            ForEach-Object { Write-Host "running: $($_.ProcessId) <- $($_.ParentProcessId) $($_.Name) $($_.CommandLine)" }
        $logs = "$env:LOCALAPPDATA\Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\DiagOutDir", "$env:TEMP\WinGet"
        Get-ChildItem $logs -Recurse -Filter *.log -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 2 |
            ForEach-Object { Write-Host "--- $($_.FullName)"; Get-Content $_.FullName -Tail 40 | Write-Host }
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    }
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
Invoke-Winget 120 'settings', '--enable', 'LocalManifestFiles'
Invoke-Winget 180 'install', '--manifest', $manifests, '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity'
$program = Join-Path $env:LOCALAPPDATA 'Programs\Lorenz\lorenz.exe'
if (-not (Test-Path $program)) { throw "winget install left no $program" }
$installed = (& $program --version) -join ' '
if ($installed -notmatch [regex]::Escape($Version)) { throw "installed '$installed', expected $Version" }
Write-Host "winget installed: $installed"
# The uninstall entry is how winget recognises the package afterwards.
$entry = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{3EA054E1-2E93-4DDD-8519-122020F8DE05}_is1'
if ($entry.DisplayVersion -ne $Version) { throw "the uninstall entry says $($entry.DisplayVersion), expected $Version" }
Invoke-Winget 300 'uninstall', '--manifest', $manifests, '--silent', '--disable-interactivity'
if (Test-Path $program) { throw "winget uninstall left $program" }
Write-Host "The manifests of $Version pass winget validate, install and uninstall."
