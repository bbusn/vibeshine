function Assert-Installation([string]$Path){
  if([IO.Path]::GetFullPath($Path).TrimEnd('\') -ne 'C:\Program Files\MoonlightMic'){throw 'Unexpected installation path'}
  if((Get-Item -LiteralPath $Path).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Installation is a reparse point'}
}
function Assert-Pairings([string]$Before,[string]$After,[switch]$AllowAdditional){
  $a=Get-Content -LiteralPath $Before -Raw|ConvertFrom-Json
  $b=Get-Content -LiteralPath $After -Raw|ConvertFrom-Json
  foreach($key in @('username','password','salt')){if([string]$a.$key -cne [string]$b.$key){throw "Host credential changed: $key"}}
  if($a.root.uniqueid -cne $b.root.uniqueid){throw 'Host UUID changed'}
  $old=@($a.root.named_devices);$new=@($b.root.named_devices)
  if(($AllowAdditional -and $new.Count -lt $old.Count) -or (!$AllowAdditional -and $old.Count -ne $new.Count)){throw 'Paired client count changed'}
  foreach($client in $old){
    $matches=@($new|Where-Object uuid -EQ $client.uuid)
    if($matches.Count -ne 1){throw 'A paired client identity was lost or duplicated'}
    $current=$matches[0]
    if($client.cert -cne $current.cert -or [uint32]$client.perm -ne [uint32]$current.perm){throw 'Paired client certificate or permission changed'}
    foreach($key in @('name','enabled','allow_sleep','allow_client_commands','always_use_virtual_display','display_mode','enable_legacy_ordering')){
      if([string]$client.$key -ne [string]$current.$key){throw "Paired client preference changed: $key"}
    }
  }
  return $new.Count
}
function Restore-Apollo([string]$Installation,[string]$Snapshot){
  Assert-Installation $Installation
  if(!(Test-Path -LiteralPath "$Snapshot\installation\config\sunshine_state.json")){throw 'Rollback snapshot is incomplete'}
  $service=Get-Service SunshineService -ErrorAction SilentlyContinue
  if($service){Stop-Service SunshineService -Force -ErrorAction SilentlyContinue;Set-Service SunshineService -StartupType Disabled}
  if($service -and (Test-Path "$Snapshot\created-sunshine-service.txt")){
    & sc.exe delete SunshineService|Out-Null
    Get-NetFirewallRule -Name 'Vibeshine-Microphone-*' -ErrorAction SilentlyContinue|Remove-NetFirewallRule
  }
  Get-Process sunshine -ErrorAction SilentlyContinue|Where-Object Path -EQ "$Installation\sunshine.exe"|Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
  foreach($item in Get-ChildItem -LiteralPath "$Snapshot\installation" -Force){Copy-Item -LiteralPath $item.FullName -Destination $Installation -Recurse -Force}
  Set-Service ApolloService -StartupType Automatic
  Start-Service ApolloService
  (Get-Service ApolloService).WaitForStatus('Running',[TimeSpan]::FromSeconds(30))
  Assert-Pairings "$Snapshot\installation\config\sunshine_state.json" "$Installation\config\sunshine_state.json"|Out-Null
  @{restored='Apollo';utc=[DateTime]::UtcNow.ToString('o')}|ConvertTo-Json|Set-Content "$Snapshot\rollback.json" -Encoding UTF8
}
