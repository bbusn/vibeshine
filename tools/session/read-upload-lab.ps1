$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
# What the file upload checks left in the lab user's Downloads folder: every file
# whose name starts with "Envoi", with its size, hash and owner, partial files
# included. The driver compares them with what it sent.
$downloads='C:\Users\ApolloLab\Downloads'
$files=@()
if(Test-Path $downloads){
    $files=@(Get-ChildItem -LiteralPath $downloads -File -Force|Where-Object Name -like 'Envoi*'|Sort-Object Name|ForEach-Object{
        @{name=$_.Name;bytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
          owner=(Get-Acl -LiteralPath $_.FullName).Owner}
    })
}
@{folder=$downloads;files=$files}
