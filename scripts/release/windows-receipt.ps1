[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('x64','arm64')][string] $Arch)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw 'Run only on a disposable hosted runner.' }
if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString() -ne $Arch) { throw 'Use the native runner.' }
$build = Resolve-Path "build/windows/$Arch"
$installer = @(Get-ChildItem "$build/dist/Knell-setup-*-windows-$Arch.exe")
if ($installer.Count -ne 1) { throw 'Expected one installer.' }
$directory = Join-Path $env:LOCALAPPDATA 'Programs\Knell'
if (Test-Path $directory) { throw 'Refusing to replace a previous installation.' }
$flags = @('/VERYSILENT','/NORESTART','/SUPPRESSMSGBOXES')
$setup = Start-Process $installer[0].FullName -ArgumentList $flags -PassThru -Wait
if ($setup.ExitCode -ne 0) { throw "Setup exited with $($setup.ExitCode)." }
$exe = "$directory\Knell.exe"
if ((Get-FileHash $exe).Hash -ne (Get-FileHash "$build/Knell.exe").Hash) { throw 'Installed app differs from the build.' }
$link = Join-Path ([Environment]::GetFolderPath('Programs')) 'Knell.lnk'
if (!(Test-Path $link)) { throw 'Missing Start menu entry.' }
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public class KnellWindow {
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr hwnd, int id);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hwnd, uint msg, IntPtr wParam, StringBuilder text);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
    public struct Rect { public int x, y, width, height; }
}
'@
$process = Start-Process $exe -PassThru
if (!$process.WaitForInputIdle(10000)) { throw 'Knell did not become ready.' }
$process.Refresh()
$handle = $process.MainWindowHandle
if (!$handle) { throw 'Knell did not open a window.' }
$button = [KnellWindow]::GetDlgItem($handle,112)
$statusLine = [KnellWindow]::GetDlgItem($handle,114)
if (!$button -or !$statusLine) { throw 'Missing Knell controls.' }
$caption = New-Object Text.StringBuilder 256
[void][KnellWindow]::SendMessage($button,13,256,$caption)
if ($caption.ToString() -cne 'Test') { throw 'The local Test button is missing.' }
[void][KnellWindow]::PostMessage($button,245,0,0)
$timer = [Diagnostics.Stopwatch]::StartNew()
do {
    Start-Sleep -Milliseconds 150
    [void][KnellWindow]::SendMessage($statusLine,13,256,$caption)
} while (!$caption.ToString().StartsWith('Tested ') -and $timer.Elapsed.TotalSeconds -lt 8)
Write-Host "Knell $Arch · $($caption.ToString())"
$bounds = New-Object KnellWindow+Rect
if (![KnellWindow]::GetClientRect($handle, [ref] $bounds)) { throw 'No client area.' }
$frame = New-Object Drawing.Bitmap $bounds.width,$bounds.height
$drawing = [Drawing.Graphics]::FromImage($frame)
$dc = $drawing.GetHdc()
[void][KnellWindow]::PrintWindow($handle,$dc,3)
$drawing.ReleaseHdc($dc)
$frame.Save("$build\knell-$Arch.png",[Drawing.Imaging.ImageFormat]::Png)
$drawing.Dispose()
$frame.Dispose()
[void][KnellWindow]::PostMessage($handle,273,116,0)
if (!$process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Knell did not quit cleanly.' }
if (!$caption.ToString().StartsWith('Tested ')) { throw 'Knell did not finish its local run.' }
$uninstaller = Get-ChildItem -LiteralPath $directory -Filter 'unins*.exe'
$remove = Start-Process $uninstaller.FullName -ArgumentList $flags -Wait -PassThru
if ($remove.ExitCode -ne 0 -or (Test-Path $exe) -or (Test-Path $link)) { throw 'Uninstall did not complete.' }
Write-Host "Verified Windows $Arch installation, launch, local run, exit and removal."
