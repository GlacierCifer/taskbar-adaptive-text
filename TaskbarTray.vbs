Set sh = CreateObject("WScript.Shell")
ps = Replace(WScript.ScriptFullName, "TaskbarTray.vbs", "TaskbarTray.ps1")
sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps & """", 0, False
