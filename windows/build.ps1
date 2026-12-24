# Builds Chef Driver for Windows into windows\dist\ChefDriver, and a zip beside it.
# Needs Swift 6.2 or later (swift.org) and the .NET 10 SDK on PATH. -Scratch keeps Swift's build files elsewhere.
# -Trial makes a copy to try beside the installed app: windows\dist\ChefDriverTrial, with its own settings and no zip.
param([string]$Scratch = "$PSScriptRoot\..\.build", [switch]$Trial)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$out = Join-Path $PSScriptRoot $(if ($Trial) { 'dist\ChefDriverTrial' } else { 'dist\ChefDriver' })

function Assert-Success([string]$What) { if ($LASTEXITCODE -ne 0) { throw "$What failed ($LASTEXITCODE)" } }

# The engine, and what a hand in front of the camera means: two processes, one runtime.
foreach ($product in 'chef-engine', 'chef-hands') {
    swift build -c release --product $product --package-path $root --scratch-path $Scratch
    Assert-Success "swift build $product"
}
$bin = swift build -c release --product chef-engine --package-path $root --scratch-path $Scratch --show-bin-path
Assert-Success 'swift build --show-bin-path'
$engine = Join-Path $bin 'chef-engine.exe'

# The Swift runtime the engine needs beside it.
$runtime = $env:PATH -split ';' | Where-Object { $_ -and (Test-Path (Join-Path $_ 'swiftCore.dll')) -and (Test-Path (Join-Path $_ '_FoundationICU.dll')) } | Select-Object -First 1
if (-not $runtime) { throw 'The Swift runtime folder is not on PATH.' }

if (Test-Path $out) { Remove-Item $out -Recurse -Force }
dotnet publish "$PSScriptRoot\ChefDriver\ChefDriver.csproj" -c Release -r win-x64 --self-contained true -p:DebugType=none -o $out --nologo -v q
Assert-Success 'dotnet publish'
$target = New-Item -ItemType Directory -Force (Join-Path $out 'engine')
Copy-Item $engine, (Join-Path $bin 'chef-hands.exe') $target
Get-ChildItem $runtime -Filter *.dll | Where-Object Name -notin 'swiftRemoteMirror.dll', 'swiftDistributed.dll', 'swift_Differentiation.dll', 'vccorlib140.dll', 'concrt140.dll' | Copy-Item -Destination $target
# What sees the hand is written in C++, and its runtime isn't on every PC.
'msvcp140.dll', 'msvcp140_1.dll', 'vcruntime140.dll', 'vcruntime140_1.dll' | ForEach-Object { Copy-Item (Join-Path $runtime $_) $out }
Remove-Item (Join-Path $out '*.lib') # for programs in C++ only
Copy-Item "$root\LICENSE" $out -ErrorAction SilentlyContinue

if ($Trial) { Set-Content (Join-Path $out 'trial.txt') 'A copy to try out. It keeps its own settings in %APPDATA%\Chef Driver trial.'; $out; return }

$zip = Join-Path $PSScriptRoot 'dist\ChefDriver-windows-x64.zip'
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive $out $zip
'{0}  {1:N0} MB' -f $zip, ((Get-Item $zip).Length / 1MB)
