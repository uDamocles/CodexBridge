$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$version = ((Get-Content "$root/frontend/pubspec.yaml" | Select-String '^version:').Line -replace '^version:\s*','').Split('+')[0]
$bundle = "$root/frontend/build/windows/x64/runner/Release"
if (-not (Test-Path "$bundle/CodexBridge.exe")) { throw 'Run flutter build windows --release first.' }
$output = if ($env:CODEX_BRIDGE_DESKTOP_OUTPUT) { $env:CODEX_BRIDGE_DESKTOP_OUTPUT } else { "$root/dist/desktop" }
New-Item -ItemType Directory -Force $output | Out-Null
# CMake copies the VC runtime next to the executable for application-local use.
foreach ($dll in @('msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll')) {
    if (-not (Test-Path "$bundle/$dll")) { throw "Required runtime missing from bundle: $dll" }
}
$licenses = New-Item -ItemType Directory -Force "$bundle/licenses"
Copy-Item "$root/LICENSE" "$licenses/LICENSE"
Copy-Item "$root/frontend/THIRD_PARTY_NOTICES.md" "$licenses/THIRD_PARTY_NOTICES.md"
Copy-Item "$root/frontend/assets/fonts/OFL.txt" "$licenses/OFL.txt"
Copy-Item "$root/docs/readme-viewer/markdown-LICENSE.txt" "$licenses/markdown-LICENSE.txt"
$iscc = "${env:ProgramFiles(x86)}/Inno Setup 6/ISCC.exe"
if (-not (Test-Path $iscc)) { throw 'Install Inno Setup 6 to build the Windows installer.' }
$unsigned = -not $env:CODEX_BRIDGE_WINDOWS_PFX
$suffix = if ($unsigned) { '-unsigned' } else { '' }
$name = "codex-bridge-$version-windows-amd64$suffix-setup"
if (Test-Path "$output/$name.exe") { throw 'Output exists; select another output directory.' }
if (-not $unsigned) {
    $signtool = Get-ChildItem "${env:ProgramFiles(x86)}/Windows Kits/10/bin/*/x64/signtool.exe" | Sort-Object FullName | Select-Object -Last 1
    if (-not $signtool) { throw 'Windows SDK signtool is missing.' }
    & $signtool.FullName sign /fd SHA256 /td SHA256 /tr 'http://timestamp.digicert.com' /f $env:CODEX_BRIDGE_WINDOWS_PFX /p $env:CODEX_BRIDGE_WINDOWS_PFX_PASSWORD "$bundle/CodexBridge.exe"
    if ($LASTEXITCODE -ne 0) { throw 'Application signing failed.' }
}
& $iscc "/DAppVersion=$version" "/DSourceRoot=$root" "/DBundleDir=$bundle" "/DOutputDir=$output" "/DOutputName=$name" "$root/packaging/windows/setup.iss"
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup failed.' }
if (-not $unsigned) {
    $signtool = Get-ChildItem "${env:ProgramFiles(x86)}/Windows Kits/10/bin/*/x64/signtool.exe" | Sort-Object FullName | Select-Object -Last 1
    if (-not $signtool) { throw 'Windows SDK signtool is missing.' }
    & $signtool.FullName sign /fd SHA256 /td SHA256 /tr 'http://timestamp.digicert.com' /f $env:CODEX_BRIDGE_WINDOWS_PFX /p $env:CODEX_BRIDGE_WINDOWS_PFX_PASSWORD "$output/$name.exe"
    if ($LASTEXITCODE -ne 0) { throw 'Windows signing failed.' }
    & $signtool.FullName verify /pa "$output/$name.exe"
    if ($LASTEXITCODE -ne 0) { throw 'Windows signature verification failed.' }
}
Write-Output "$output/$name.exe"
if ($unsigned) { Write-Output 'Windows installer without an Authenticode certificate.' }
