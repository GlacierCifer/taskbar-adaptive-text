Set sh = CreateObject("WScript.Shell")
ps = Replace(WScript.ScriptFullName, "Restore.vbs", "TaskbarStyle.ps1")
sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps & """ -Apply", 0, False
