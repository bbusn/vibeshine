$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Disposable stream test VM only'}
# Removes what the file upload checks put in the lab user's Downloads folder.
$downloads='C:\Users\ApolloLab\Downloads'
$removed=0
if(Test-Path $downloads){
    Get-ChildItem -LiteralPath $downloads -File -Force|Where-Object Name -like 'Envoi*'|ForEach-Object{
        Remove-Item -LiteralPath $_.FullName -Force;$removed++
    }
}
@{removed=$removed}
