# ltsc-essentials

One command to put the **latest** versions of these on Windows 10/11, including **LTSC / IoT Enterprise LTSC**, which ship without them:

- **Microsoft Store**
- **winget** (App Installer)
- **Windows Terminal**
- **PowerShell 7**

## Install

Open **PowerShell** and run:

```powershell
irm https://raw.githubusercontent.com/ycinhdj/ltsc-essentials/main/install.ps1 | iex
```

The script asks for administrator rights once (a UAC prompt), then does the rest. You can run it again at any time: anything already installed is skipped or upgraded to the latest version.

## What it does

| Step | How |
|---|---|
| Microsoft Store | `wsreset -i`, Microsoft's built-in Store installer for LTSC, then a Store self-update scan |
| winget | Latest `.msixbundle` + dependencies from [microsoft/winget-cli releases](https://github.com/microsoft/winget-cli/releases/latest) |
| Windows Terminal | `winget install Microsoft.WindowsTerminal` |
| PowerShell 7 | `winget install Microsoft.PowerShell` |

Everything comes from official Microsoft sources. Temporary downloads are deleted when the script finishes.

## Notes

- Requires Windows 10 1809 (build 17763) or newer. Works on x64 and ARM64.
- Afterwards, open a **new** terminal window so `winget` and `pwsh` are on PATH.
- **Over SSH** it works too, as long as the same user is also signed in on the PC's screen. Windows won't install Store apps from an SSH logon, so the script re-runs itself inside that desktop session (a one-shot scheduled task, removed afterwards) and streams the output back to your SSH window.
- Store, winget and Terminal are installed for the account that runs the script. If you elevate with a *different* admin account, they go to that account instead. Run it while signed in as the user who should have them.
- Want to read it first? [install.ps1](install.ps1). Or download and run it locally:
  ```powershell
  irm https://raw.githubusercontent.com/ycinhdj/ltsc-essentials/main/install.ps1 -OutFile install.ps1
  powershell -ExecutionPolicy Bypass -File .\install.ps1
  ```

## License

MIT
