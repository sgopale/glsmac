$ErrorActionPreference = "Stop"

if (-not [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform(
    [System.Runtime.InteropServices.OSPlatform]::Windows
) -or [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne "Arm64") {
    throw "This build requires an ARM64 Windows host."
}

Get-Command cmake, ninja, git -ErrorAction Stop | Out-Null

$sourceDir = Split-Path $PSScriptRoot -Parent
$buildDir = Join-Path $sourceDir "build/windows-arm64"
$outputDir = Join-Path $sourceDir "out/windows-arm64"
$toolchainVersion = "20261215"
$toolchainSha256 = "229e7ee3a76c1a8a1814691508bbd1671976262f7b63b9c260aeac3bad047bc6"
$toolchainName = "llvm-mingw-$toolchainVersion-ucrt-aarch64"
$toolchainDir = Join-Path $sourceDir "out/toolchains"
$toolchainArchive = Join-Path $toolchainDir "$toolchainName.zip"

New-Item -ItemType Directory -Force -Path $toolchainDir, $outputDir | Out-Null
Invoke-WebRequest -Uri "https://github.com/mstorsjo/llvm-mingw/releases/download/$toolchainVersion/$toolchainName.zip" -OutFile $toolchainArchive
if ((Get-FileHash $toolchainArchive -Algorithm SHA256).Hash -ne $toolchainSha256) {
    throw "The llvm-mingw archive does not match its SHA-256 digest."
}
Expand-Archive -Path $toolchainArchive -DestinationPath $toolchainDir -Force
$toolchainBin = (Join-Path $toolchainDir "$toolchainName/bin").Replace('\', '/')
$env:PATH = "$toolchainBin;$env:PATH"

& aarch64-w64-mingw32-clang++ --version
if ($LASTEXITCODE -ne 0) {
    throw "The native ARM64 compiler could not start."
}

& cmake -S $sourceDir -B $buildDir -G Ninja `
    "-DCMAKE_C_COMPILER=$toolchainBin/aarch64-w64-mingw32-clang.exe" `
    "-DCMAKE_CXX_COMPILER=$toolchainBin/aarch64-w64-mingw32-clang++.exe" `
    "-DCMAKE_RC_COMPILER=$toolchainBin/aarch64-w64-mingw32-windres.exe" `
    -DCMAKE_BUILD_TYPE=PortableARM64 "-DCMAKE_POLICY_VERSION_MINIMUM=3.5"
if ($LASTEXITCODE -ne 0) {
    throw "CMake configuration failed."
}
& cmake --build $buildDir --parallel 4
if ($LASTEXITCODE -ne 0) {
    throw "The Windows ARM64 build failed."
}

$exe = Join-Path $buildDir "bin/GLSMAC.exe"
$bytes = [System.IO.File]::ReadAllBytes($exe)
if ($bytes.Length -lt 64 -or [BitConverter]::ToUInt16($bytes, 0) -ne 0x5a4d) {
    throw "GLSMAC.exe is not a Windows executable."
}
$peOffset = [BitConverter]::ToInt32($bytes, 0x3c)
if ($peOffset -lt 0 -or $peOffset -gt $bytes.Length - 26 `
    -or [BitConverter]::ToUInt32($bytes, $peOffset) -ne 0x00004550 `
    -or [BitConverter]::ToUInt16($bytes, $peOffset + 4) -ne 0xaa64 `
    -or [BitConverter]::ToUInt16($bytes, $peOffset + 24) -ne 0x020b) {
    throw "GLSMAC.exe is not a PE32+ ARM64 executable."
}

$process = Start-Process -FilePath $exe -ArgumentList "--version" -Wait -PassThru `
    -RedirectStandardOutput (Join-Path $outputDir "version.txt") `
    -RedirectStandardError (Join-Path $outputDir "version-error.txt")
Get-Content (Join-Path $outputDir "version.txt")
Get-Content (Join-Path $outputDir "version-error.txt")
if ($process.ExitCode -ne 0) {
    throw "GLSMAC.exe --version failed with exit code $($process.ExitCode)."
}

$sourceCommit = & git -C $sourceDir rev-parse HEAD
if ($LASTEXITCODE -ne 0) {
    throw "Could not determine the source revision."
}
$buildInfo = Join-Path $outputDir "build-info.txt"
@(
    "Source commit: $sourceCommit"
    "Build host: Windows ARM64"
    "Toolchain: $toolchainName"
    "Toolchain SHA-256: $toolchainSha256"
    "GLSMAC.exe SHA-256: $((Get-FileHash $exe -Algorithm SHA256).Hash.ToLowerInvariant())"
) | Set-Content -Path $buildInfo -Encoding ascii

$archive = Join-Path $outputDir "glsmac-win-arm64-native.zip"
Compress-Archive -Path $exe, (Join-Path $sourceDir "GLSMAC_data"), $buildInfo `
    -DestinationPath $archive -Force
"$((Get-FileHash $archive -Algorithm SHA256).Hash.ToLowerInvariant())  $(Split-Path $archive -Leaf)" |
    Set-Content -Path "$archive.sha256" -Encoding ascii
Write-Output "Built $archive on Windows ARM64."
