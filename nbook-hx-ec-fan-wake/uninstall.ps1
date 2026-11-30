# Removes the EC wake fix (scheduled task and C:\ProgramData\EcWakeFix). Run as administrator.
# PawnIO itself stays installed (other tools such as LibreHardwareMonitor use it as well).
Unregister-ScheduledTask -TaskName 'EC Wake Fix' -Confirm:$false -ErrorAction SilentlyContinue
Remove-Item 'C:\ProgramData\EcWakeFix' -Recurse -Force -ErrorAction SilentlyContinue
"EC Wake Fix entfernt; PawnIO bleibt installiert."
