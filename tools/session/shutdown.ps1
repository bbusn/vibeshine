$ErrorActionPreference='Stop'
if($env:COMPUTERNAME -ne 'APOLLO-MICTEST'){throw 'Shutdown is restricted to the disposable lab guest'}
Start-Process shutdown.exe -WindowStyle Hidden -ArgumentList @('/s','/f','/t','10')
'Disposable guest shutdown scheduled'
