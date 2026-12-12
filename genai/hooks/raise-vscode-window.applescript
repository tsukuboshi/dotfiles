-- Raise the VS Code window showing a folder, run by toast-notify.sh when its
-- toast is clicked. Usage: osascript raise-vscode-window.applescript <folder name>
-- The window is found by its title, which by default is the folder name alone
-- or "<active editor> — <folder name>" with an em dash. When no window matches,
-- or System Events lacks the Accessibility or Automation permission, it does
-- nothing, so a click never opens a new window.
on run argv
	try
		set folderName to item 1 of argv
		set suffix to " — " & folderName
		tell application "System Events"
			tell process "Code"
				repeat with w in windows
					set windowName to name of w
					if windowName is folderName or windowName ends with suffix then
						perform action "AXRaise" of w
						tell application id "com.microsoft.VSCode" to activate
						exit repeat
					end if
				end repeat
			end tell
		end tell
	end try
end run
