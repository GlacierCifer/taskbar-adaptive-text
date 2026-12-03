Set sh = CreateObject("WScript.Shell")
ps = Replace(WScript.ScriptFullName, "TaskbarPanel.vbs", "TaskbarStyle.ps1")
sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & ps & """", 0, False
