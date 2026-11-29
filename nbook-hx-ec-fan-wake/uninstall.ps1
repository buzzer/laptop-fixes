# Removes the EC wake fix (scheduled task and C:\ProgramData\EcWakeFix). Run as administrator.
# inpoutx64 itself stays installed but disabled, as before.
Unregister-ScheduledTask -TaskName 'EC Wake Fix' -Confirm:$false -ErrorAction SilentlyContinue
Remove-Item 'C:\ProgramData\EcWakeFix' -Recurse -Force -ErrorAction SilentlyContinue
& sc.exe config inpoutx64 start= disabled | Out-Null
"EC Wake Fix entfernt; inpoutx64: $((Get-Service inpoutx64).StartType)"
