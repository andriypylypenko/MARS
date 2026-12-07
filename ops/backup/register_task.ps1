# Registers the daily MARS backup in Windows Task Scheduler (run once, as your user).
# Runs daily at 21:40 and also catches up at next logon/wake if the PC was off.
param(
  [string]$Script = "$PSScriptRoot\mars_backup.ps1",
  [string]$Time   = "21:40",
  [string]$Extra  = ""          # e.g. "-DropScratch" once you approve dropping the scratch DB
)
$action   = New-ScheduledTaskAction -Execute "powershell.exe" `
            -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$Script`" $Extra"
$trigger  = New-ScheduledTaskTrigger -Daily -At $Time
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
Register-ScheduledTask -TaskName "MARS DB backup" -Action $action -Trigger $trigger -Settings $settings `
  -Description "pg_dump -> order fix -> restore drill -> git commit/push" -Force
