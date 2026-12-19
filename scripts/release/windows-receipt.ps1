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
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string kind, string title);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint process);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr hwnd, int id);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr SendMessageW(IntPtr hwnd, uint msg, IntPtr wParam, [Out] StringBuilder text);
    public static string Caption(IntPtr hwnd) {
        var text = new StringBuilder(256);
        SendMessageW(hwnd, 0x000D, (IntPtr)text.Capacity, text);
        return text.ToString();
    }
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hwnd, out Rect rect);
    public struct Rect { public int x, y, width, height; }
}
'@
$process = Start-Process $exe -PassThru
$startup = [Diagnostics.Stopwatch]::StartNew()
do {
    Start-Sleep -Milliseconds 150
    $process.Refresh()
    if ($process.HasExited) { throw "Knell exited during launch with code $($process.ExitCode)." }
    $handle = [KnellWindow]::FindWindow('WLKR.SI.Knell','Knell')
    [uint32]$ownerId = 0
    [void][KnellWindow]::GetWindowThreadProcessId($handle, [ref] $ownerId)
    $ready = $handle -ne [IntPtr]::Zero -and $ownerId -eq $process.Id -and [KnellWindow]::IsWindowVisible($handle)
} while (!$ready -and $startup.Elapsed.TotalSeconds -lt 15)
if (!$ready) { throw "Knell has no visible window. Handle $handle, owner $ownerId, app $($process.Id)." }
Write-Host "Opened Knell on Windows $Arch after $($startup.ElapsedMilliseconds) ms."
$button = [KnellWindow]::GetDlgItem($handle,112)
$statusLine = [KnellWindow]::GetDlgItem($handle,114)
if ($button -eq [IntPtr]::Zero -or $statusLine -eq [IntPtr]::Zero) { throw 'Missing Knell controls.' }
function Save-Panel {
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
}
Save-Panel
$label = [KnellWindow]::Caption($button)
if ($label -cne 'Test') {
    foreach ($number in 100..114) {
        $item = [KnellWindow]::GetDlgItem($handle,$number)
        Write-Host "$number · $([KnellWindow]::Caption($item))"
    }
    throw "Expected the local Test button, got '$label'."
}
[void][KnellWindow]::PostMessage($button,245,0,0)
$timer = [Diagnostics.Stopwatch]::StartNew()
do {
    Start-Sleep -Milliseconds 150
    $caption = [KnellWindow]::Caption($statusLine)
} while (!$caption.StartsWith('Tested ') -and $timer.Elapsed.TotalSeconds -lt 8)
Write-Host "Knell $Arch · $caption"
Save-Panel
[void][KnellWindow]::PostMessage($handle,273,116,0)
if (!$process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Knell did not quit cleanly.' }
if (!$caption.StartsWith('Tested ')) { throw 'Knell did not finish its local run.' }
$uninstaller = Get-ChildItem -LiteralPath $directory -Filter 'unins*.exe'
$remove = Start-Process $uninstaller.FullName -ArgumentList $flags -Wait -PassThru
if ($remove.ExitCode -ne 0 -or (Test-Path $exe) -or (Test-Path $link)) { throw 'Uninstall did not complete.' }
Write-Host "Verified Windows $Arch installation, launch, local run, exit and removal."
