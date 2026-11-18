$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root 'build\microphone-tests'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$programFiles = [Environment]::GetFolderPath('ProgramFilesX86')
$vs = & "$programFiles\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products '*' -property installationPath
$msvc = (Get-ChildItem -LiteralPath "$vs\VC\Tools\MSVC" -Directory | Sort-Object Name -Descending | Select-Object -First 1).FullName
$sdk = "$programFiles\Windows Kits\10"
$version = '10.0.26100.0'
$include = @("$msvc\include","$sdk\Include\$version\shared","$sdk\Include\$version\um","$sdk\Include\$version\ucrt")
$flags = @('/nologo','/std:c++17','/EHsc','/W4','/WX','/Od','/RTC1','/MTd','/Zi','/DNOMINMAX')
foreach ($path in $include) { $flags += "/I$path" }
Push-Location $out
try {
    & "$msvc\bin\Hostx64\x64\cl.exe" @flags "$root\tools\tests\microphone_contracts.cpp" "$root\src\microphone.cpp" "/Fe$out\contracts.exe" /link "/libpath:$msvc\lib\x64" "/libpath:$sdk\Lib\$version\ucrt\x64" "/libpath:$sdk\Lib\$version\um\x64" bcrypt.lib avrt.lib ole32.lib
    if ($LASTEXITCODE -ne 0) { throw 'Microphone test compilation failed' }
    & "$out\contracts.exe"
    if ($LASTEXITCODE -ne 0) { throw 'Microphone contract failed' }
} finally { Pop-Location }
