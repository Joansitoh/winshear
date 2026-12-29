# Do the icons of the desktop survive a level and a restart? Test machine only, in steps:
#   Invoke-TestVm -Script tests/vm/desktop-icons.ps1 -Arguments prepare      fills the desktop with what people have, and notes its icons
#   Invoke-TestVm -Script winshear.ps1 -Arguments 'apply','-Preset','extreme','-Yes' -Keep ; Restart-TestVm
#   Invoke-TestVm -Script tests/vm/desktop-icons.ps1 -Arguments check -Keep  asks the shell again: any that turned into the blank page is a failure
#   Invoke-TestVm -Script winshear.ps1 -Arguments 'undo','-Yes' -Keep ; Restart-TestVm ; and the same with undone: all is back, the shortcuts byte by byte
param([Parameter(Mandatory)][ValidateSet('prepare', 'check', 'undone')][string]$Step)
. "$PSScriptRoot\..\guard.ps1"
$ErrorActionPreference = 'Stop'; $desk = [Environment]::GetFolderPath('Desktop'); $file = 'C:\out\icons.json'
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.Drawing; using System.Drawing.Imaging; using System.IO; using System.Runtime.InteropServices; using System.Security.Cryptography;
public static class ShellIcon {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Info { public IntPtr icon; public int index; public uint attributes; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string type; }
  [DllImport("shell32", CharSet = CharSet.Unicode)] static extern IntPtr SHGetFileInfo(string path, uint attributes, ref Info i, uint size, uint flags);
  [DllImport("user32")] static extern bool DestroyIcon(IntPtr h);
  // The picture the shell gives for a file, without the arrow, as a hash. byType: only by its extension, without looking at the file
  public static string Hash(string path, bool byType) {
    var i = new Info(); SHGetFileInfo(path, 0x80, ref i, (uint)Marshal.SizeOf(typeof(Info)), 0x100u | (byType ? 0x10u : 0u));
    if (i.icon == IntPtr.Zero) return "none";
    try { using (var icon = Icon.FromHandle(i.icon)) using (var b = icon.ToBitmap()) using (var m = new MemoryStream()) { b.Save(m, ImageFormat.Bmp); using (var s = SHA1.Create()) return BitConverter.ToString(s.ComputeHash(m.ToArray())).Replace("-", "").Substring(0, 12); } } finally { DestroyIcon(i.icon); }
  }
}
'@
function Get-Icons {
    $all = [ordered]@{}
    foreach ($f in Get-ChildItem $desk, "$env:PUBLIC\Desktop" -File | Sort-Object Name) { if ($f.Name -ne 'desktop.ini') { $all[$f.Name] = [ShellIcon]::Hash($f.FullName, $false) } }
    $all
}
if ($Step -eq 'prepare') {
    $sh = New-Object -ComObject WScript.Shell
    function Add-Link($name, $target, $icon) { $l = $sh.CreateShortcut("$desk\$name.lnk"); $l.TargetPath = $target; if ($icon) { $l.IconLocation = $icon }; $l.Save() }
    # real programs, each with its own way of making a shortcut
    foreach ($id in 'Mozilla.Firefox', 'VideoLAN.VLC', 'Discord.Discord', 'Valve.Steam', '7zip.7zip') {
        winget.exe install --id $id --exact --source winget --silent --accept-source-agreements --accept-package-agreements --disable-interactivity 2>&1 | Select-Object -Last 1 | ForEach-Object { "$id $LASTEXITCODE $_" }
    }
    foreach ($n in 'Discord', 'Steam') { Remove-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Run $n -ErrorAction SilentlyContinue; Get-Process $n -ErrorAction SilentlyContinue | Stop-Process -Force }   # their windows would cover the desktop in the pictures
    Add-Link 'Classic program' "$env:SystemRoot\regedit.exe"
    Add-Link 'Icon of a system file' "$env:SystemRoot\System32\cmd.exe" "$env:SystemRoot\System32\imageres.dll,109"
    Copy-Item "$env:ProgramFiles\7-Zip\7zFM.exe" "$desk\Portable.exe" -ErrorAction SilentlyContinue
    # apps of the Store, as dragging them from Start leaves them
    $apps = (New-Object -ComObject Shell.Application).NameSpace('shell:AppsFolder').Items()
    foreach ($want in 'WindowsCalculator', 'Windows\.Photos|WindowsPhotos', 'MSPaint_|Microsoft.Paint', 'WindowsStore', 'WindowsNotepad') {
        $a = @($apps | Where-Object { $_.Path -match $want })[0]; if ($a) { $l = $sh.CreateShortcut("$desk\App $($want -replace '\W').lnk"); $l.TargetPath = "shell:AppsFolder\$($a.Path)"; $l.Save() } else { "no app $want" }
    }
    Add-Type -AssemblyName System.Drawing
    $b = New-Object Drawing.Bitmap 320, 240; $g = [Drawing.Graphics]::FromImage($b); $g.Clear([Drawing.Color]::SeaGreen); foreach ($x in 'Jpeg', 'Png') { $b.Save("$desk\Picture.$($x.ToLower())", [Drawing.Imaging.ImageFormat]::$x) }
    foreach ($x in 'txt', 'pdf', 'html', 'mp3', 'mp4', 'zip', 'docx', 'log', 'ini') { [IO.File]::WriteAllText("$desk\File.$x", 'x') }
    [IO.File]::WriteAllText("$desk\Web page.url", "[InternetShortcut]`r`nURL=https://example.com/`r`n")
    $links = [ordered]@{}; Get-ChildItem $desk -Filter 'App *.lnk' | ForEach-Object { $links[$_.Name] = (Get-FileHash $_.FullName).Hash }
    [ordered]@{ blank = [ShellIcon]::Hash('x.nothing-knows-this', $true); icons = Get-Icons; links = $links } | ConvertTo-Json | Set-Content $file -Encoding utf8; Get-Content $file
    exit 0
}
$was = Get-Content $file -Raw -Encoding utf8 | ConvertFrom-Json; $now = Get-Icons; $fail = 0; $blank = [ShellIcon]::Hash('x.nothing-knows-this', $true)
# What removing these apps really costs: nothing else in Windows opens them until the person chooses. The entries say so
$known = if ($Step -eq 'check') { 'File.mp3', 'File.mp4' }
foreach ($p in $was.icons.PSObject.Properties) {
    $n = $now[$p.Name]; $app = $p.Name -like 'App *'
    if (-not $n) { if ($app -and $Step -eq 'check') { "ok    $($p.Name): gone with its app" } else { $fail++; "FAIL  $($p.Name): no longer there" } }
    elseif ($n -eq $blank -and $p.Value -ne $was.blank) { if ($p.Name -in $known) { "known $($p.Name): the blank page" } else { $fail++; "FAIL  $($p.Name): now the blank page" } }
    else { "ok    $($p.Name)$(if ($n -ne $p.Value) { ': another icon' })" }
}
if ($Step -eq 'undone') { foreach ($p in $was.links.PSObject.Properties) { if ((Test-Path "$desk\$($p.Name)") -and (Get-FileHash "$desk\$($p.Name)").Hash -eq $p.Value) { "ok    $($p.Name): the same file" } else { $fail++; "FAIL  $($p.Name): not the same file" } } }
"$fail failures"; exit $fail
