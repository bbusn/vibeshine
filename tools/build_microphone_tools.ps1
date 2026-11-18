$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'build\microphone-tools'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$programFiles = [Environment]::GetFolderPath('ProgramFilesX86')
$vs = & "$programFiles\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -property installationPath
$msvc = (Get-ChildItem -LiteralPath "$vs\VC\Tools\MSVC" -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName
$sdk = "$programFiles\Windows Kits\10"
$version = '10.0.26100.0'
$flags = @('/nologo','/std:c++17','/EHsc','/W4','/WX','/O2','/MT','/DNOMINMAX',
    "/I$msvc\include","/I$sdk\Include\$version\shared","/I$sdk\Include\$version\um","/I$sdk\Include\$version\ucrt","/I$sdk\Include\$version\winrt")
$link = @('/link',"/libpath:$msvc\lib\x64","/libpath:$sdk\Lib\$version\ucrt\x64","/libpath:$sdk\Lib\$version\um\x64")
Push-Location $out
try {
    & "$msvc\bin\Hostx64\x64\cl.exe" @flags "$PSScriptRoot\microphone-install.cpp" "/Fe$out\vibeshine-microphone-install.exe" @link setupapi.lib newdev.lib
    if($LASTEXITCODE){throw 'Signed cable installer compilation failed'}
    & "$msvc\bin\Hostx64\x64\cl.exe" @flags "$PSScriptRoot\microphone-record.cpp" "/Fe$out\apollo-microphone-probe.exe" @link ole32.lib uuid.lib advapi32.lib
    if($LASTEXITCODE){throw 'Microphone recorder compilation failed'}
    & "$msvc\bin\Hostx64\x64\cl.exe" @flags "$PSScriptRoot\microphone-endpoint.cpp" "/Fe$out\vibeshine-microphone-endpoint.exe" @link ole32.lib uuid.lib advapi32.lib setupapi.lib
    if($LASTEXITCODE){throw 'Microphone endpoint setup compilation failed'}
    & "$msvc\bin\Hostx64\x64\cl.exe" @flags "$PSScriptRoot\microphone-driver-probe.cpp" "/Fe$out\vibeshine-microphone-driver-probe.exe" @link avrt.lib
    if($LASTEXITCODE){throw 'Microphone driver timing probe compilation failed'}
} finally { Pop-Location }
