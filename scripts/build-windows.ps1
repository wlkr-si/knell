[CmdletBinding()]
param(
    [ValidateSet('x64','arm64')] [string] $Arch = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant(),
    [switch] $Package
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Set-Location (Split-Path $PSScriptRoot)
$Arch = $Arch.ToLowerInvariant()
$machine = if ($Arch -eq 'x64') { 'x86_64' } else { 'aarch64' }
$target = "$machine-pc-windows-msvc"
$toolchain = (Select-String '^channel = "([^"]+)"' rust-toolchain.toml).Matches[0].Groups[1].Value
& rustup toolchain install $toolchain --profile minimal --target $target --component rustfmt,clippy --no-self-update
if ($LASTEXITCODE) { throw 'Could not prepare Rust.' }
$version = (cargo metadata --format-version 1 --locked --no-deps --offline | ConvertFrom-Json).packages[0].version
if ($LASTEXITCODE -or $version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid release version.' }
$build = (New-Item -ItemType Directory -Force -Path "build/windows/$Arch").FullName
$app = "$build\Knell.exe"
$dist = (New-Item -ItemType Directory -Force -Path "$build/dist").FullName
$numeric = $version.Replace('.', ',') + ',0'
@"
#define KNELL_VERSION L"$version"
#define KNELL_NUMERIC $numeric
"@ | Set-Content "$build\version.h" -Encoding ascii
$env:RUSTFLAGS = '-C target-feature=+crt-static'
$env:CARGO_TARGET_DIR = "$PWD\target"
cargo fmt --check
if ($LASTEXITCODE) { throw 'Rust format check failed.' }
cargo clippy --locked --offline --release --target $target -- -D warnings
if ($LASTEXITCODE) { throw 'Rust lint failed.' }
cargo build --locked --offline --release --target $target
if ($LASTEXITCODE) { throw 'Rust build failed.' }
$vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio\Installer\vswhere.exe'
$install = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$install) { throw 'Install Visual Studio C++ desktop tools.' }
$vcvars = Join-Path $install 'VC\Auxiliary\Build\vcvarsall.bat'
$hostArch = if ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'Arm64') { 'arm64' } else { 'amd64' }
$targetArch = if ($Arch -eq 'arm64') { 'arm64' } else { 'amd64' }
$vcArch = if ($targetArch -eq $hostArch) { $hostArch } else { $hostArch + '_' + $targetArch }
Push-Location (Split-Path $vcvars)
try {
    $envList = & $env:ComSpec /d /c "vcvarsall.bat $vcArch >nul && set"
    if ($LASTEXITCODE) { throw "Visual Studio is missing $vcArch tools." }
} finally {
    Pop-Location
}
foreach ($line in $envList) {
    if ($line -match '^(PATH|LIB|LIBPATH|INCLUDE|EXTERNAL_INCLUDE)=(.*)$') {
        [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process')
    }
}
Push-Location windows
try {
    rc.exe /nologo /i "$build" /fo "$build\Knell.res" Knell.rc
    if ($LASTEXITCODE) { throw 'Windows resource compiler failed.' }
    cl.exe /nologo /O2 /MT /EHsc /std:c++20 /utf-8 /W4 /WX /DUNICODE /D_UNICODE "/FI$build\version.h" "/Fo$build\\" main.cpp input.cpp view.cpp updates.cpp "$build\Knell.res" "$env:CARGO_TARGET_DIR\$target\release\knell.lib" /link "/OUT:$app" /SUBSYSTEM:WINDOWS /MANIFEST:NO /DYNAMICBASE /NXCOMPAT /OPT:REF /OPT:ICF ole32.lib oleacc.lib uuid.lib user32.lib kernel32.lib shell32.lib gdi32.lib gdiplus.lib advapi32.lib comctl32.lib dwmapi.lib wtsapi32.lib userenv.lib ws2_32.lib ntdll.lib dbghelp.lib bcrypt.lib winhttp.lib
    if ($LASTEXITCODE) { throw 'Knell compilation failed.' }
} finally {
    Pop-Location
}
$binary = [IO.File]::ReadAllBytes($app)
$pe = [BitConverter]::ToInt32($binary, 60)
$actual = [BitConverter]::ToUInt16($binary, $pe + 4)
$expected = if ($Arch -eq 'arm64') { 0xaa64 } else { 0x8664 }
if ($actual -ne $expected -or (Get-Item $app).VersionInfo.ProductVersion -ne $version) { throw 'Wrong binary architecture or version.' }
Write-Host "Built Knell $version for Windows $Arch"
if (!$Package) { return }
$compiler = Join-Path $build 'inno\ISCC.exe'
if (!(Test-Path $compiler)) {
    $setup = Join-Path $build 'innosetup-6.7.4.exe'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/jrsoftware/issrc/releases/download/is-6_7_4/innosetup-6.7.4.exe' -OutFile $setup
    if ((Get-FileHash $setup).Hash -ne 'a549929319f9120716677c685535ca4671e4b937b5fdc87e2585f32d8eb30e8c') { throw 'Unexpected Inno Setup download.' }
    $process = Start-Process $setup -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/CURRENTUSER','/NOICONS','/PORTABLE=1',('/DIR="' + $build + '\inno"') -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw 'Could not prepare Inno Setup.' }
}
& $compiler /Qp "/DExecutable=$app" "/DArch=$Arch" "/DAppVersion=$version" "/DDestination=$dist" windows\Knell.iss
if ($LASTEXITCODE) { throw 'Installer compilation failed.' }
$setupName = "Knell-setup-$version-windows-$Arch.exe"
$hash = (Get-FileHash "$dist\$setupName" -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host "$hash  $setupName"
if ($env:GITHUB_OUTPUT) { Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "digest=$hash" }
