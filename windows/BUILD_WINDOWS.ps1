$ErrorActionPreference = 'Stop'
# Source files are UTF-8 even on Windows hosts using legacy system code pages.
$env:PYTHONUTF8 = '1'
Set-Location $PSScriptRoot
function Run {
    $exe=$args[0]; $rest=@($args | Select-Object -Skip 1)
    & $exe @rest
    if ($LASTEXITCODE -ne 0) { throw "$exe failed ($LASTEXITCODE)" }
}
if ($env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { throw 'Build on Windows x64.' }
foreach ($c in @('flutter','dart','python')) { if (!(Get-Command $c -ErrorAction SilentlyContinue)) { throw "Install $c first." } }
$iscc=(Get-Command ISCC.exe -ErrorAction SilentlyContinue)
if ($iscc) { $iscc=$iscc.Source } else { $iscc=Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe' }
if (!(Test-Path $iscc)) { throw 'Install Inno Setup 6.' }
$csc=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (!(Test-Path $csc)) { throw 'Install .NET Framework 4.x.' }
# Use an actual Windows SDK Manifest Tool, not just an XML source check.
$sdk = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
$mt = Get-ChildItem $sdk -Filter mt.exe -File -Recurse | Where-Object { $_.Directory.Name -eq 'x64' } | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
if (!$mt) { throw 'Windows SDK manifest tool is missing.' }
Run python -B CHECK_SOURCE.py
$root=$PSScriptRoot
$work=Join-Path $root ('work\windows-'+[guid]::NewGuid().ToString('N'))
$dist=Join-Path $root 'dist'
New-Item -ItemType Directory -Force $dist,(Split-Path $work)|Out-Null
Run flutter create --no-pub --org cc.vpscontrol --project-name vcc_client --platforms windows $work
Remove-Item -Recurse -Force "$work\lib","$work\test","$work\analysis_options.yaml" -ErrorAction SilentlyContinue
Copy-Item -Recurse "$root\lib","$root\test","$root\assets" $work
Copy-Item "$root\pubspec.yaml" $work -Force
Run python -B "$root\native\windows\prepare.py" $work
Push-Location $work
try {
    Run flutter pub get
    Run dart run flutter_vless:setup --platform windows --vpn --arch x64
    Run dart run flutter_vless:doctor --platform windows --vpn --arch x64
    Run flutter analyze --no-fatal-infos --no-fatal-warnings
    Run flutter test
    Run flutter build windows --release
    $bundle=Join-Path $work 'build\windows\x64\runner\Release'
    Run $csc /nologo /target:winexe /platform:x64 /reference:System.Windows.Forms.dll /reference:Microsoft.CSharp.dll "/win32manifest:$root\native\windows\launcher.manifest" "/win32icon:$root\native\windows\app_icon.ico" "/out:$bundle\VPS-Control-Client.exe" "$root\native\windows\Launcher.cs" "$root\native\windows\Startup.cs"
    Run $csc /nologo /target:exe /platform:x64 /reference:Microsoft.CSharp.dll "/out:$work\startup-definition-test.exe" "$root\native\windows\Startup.cs" "$root\native\windows\StartupTest.cs"
    Run "$work\startup-definition-test.exe"
    # Assert privilege elevation survived linking for BOTH executables.
    foreach ($binary in @('vcc_client.exe','VPS-Control-Client.exe')) {
        $manifestPath = Join-Path $work "$binary.embedded.manifest"
        Run $mt "-inputresource:$bundle\$binary;#1" "-out:$manifestPath"
        [xml]$embedded = Get-Content -Raw -Encoding UTF8 $manifestPath
        $levels = @($embedded.SelectNodes("//*[local-name()='requestedExecutionLevel']"))
        if ($levels.Count -ne 1 -or $levels[0].GetAttribute('level') -ne 'requireAdministrator' -or $levels[0].GetAttribute('uiAccess') -ne 'false') {
            throw "$binary has incorrect embedded UAC manifest"
        }
    }
    Write-Host "WINDOWS EMBEDDED UAC MANIFESTS PASS"
    Run python -B "$root\native\windows\verify.py" $bundle
    Run $iscc "/DAppSource=$bundle" "/DOutputFolder=$dist" "$root\native\windows\installer.iss"
    Get-FileHash -Algorithm SHA256 "$dist\VPS-Control-Client-1.0.14-Windows-x64-Setup.exe"
} finally { Pop-Location }
