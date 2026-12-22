# x86.ps1 - run the Promise card 86Box build on a VM and drive it through 86Box's
# automation socket (no clicking). Adapted from the VLB project's
#
#   x86.ps1 -Vm at -Start                     start vms\at, held (machine paused)
#   x86.ps1 -Vm at 'release' 'wait text 20000 A:\>' '!text'
#   x86.ps1 -Vm at '!type dir c:' '!enter' 'step 3000' '!text'
#   x86.ps1 -Vm at -Stop
#
# Steps: raw automation requests ('step 2000', 'wait text 30000 A:\>',
# 'screenshot C:\x.png', 'hold', 'release'), or
#   !text            print the text screen
#   !type <text>     type it (US layout)
#   !enter           press Enter
#   !key <hex>       press and release one set-1 scancode
#   !cmd <text>      type it, Enter, then wait (up to 60 s) for the DOS prompt
#                    to come back on the last line
#   !do <text>       clear the screen, run one command, print the non-empty lines
#   !log             what 86Box logged
# The card: <vm>\promise_cache.log (commands, if the log setting is on).
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)] [string]$Vm,
    [int]$Port = 7741,
    [switch]$Start,
    [switch]$Stop,
    [switch]$KeepNvr,
    [Parameter(ValueFromRemainingArguments)] [string[]]$Steps
)
$ErrorActionPreference = 'Stop'
$emu = Split-Path $PSScriptRoot -Parent
$VmDir = if (Test-Path $Vm) { (Resolve-Path $Vm).Path } else { Join-Path $emu "vms\$Vm" }
$pidFile = Join-Path $VmDir 'x86.pid'

if ($Stop) {
    if (Test-Path $pidFile) {
        $id = [int](Get-Content $pidFile)
        Stop-Process -Id $id -ErrorAction SilentlyContinue
        Remove-Item $pidFile
        "stopped $id"
    }
    return
}

if ($Start) {
    $exe = Join-Path $emu 'tree\build\src\86Box.exe'
    $env:PATH = "C:\msys64\ucrt64\bin;$env:PATH"
    Remove-Item (Join-Path $VmDir 'automation.token') -ErrorAction SilentlyContinue
    # A fresh CMOS every start: an NVRAM saved by a killed 86Box can hang POST.
    if (-not $KeepNvr) { Remove-Item -Recurse (Join-Path $VmDir 'nvr') -ErrorAction SilentlyContinue }
    $log = Join-Path $VmDir '86box.log'
    $a = @('-P', "`"$VmDir`"", '-R', '"D:\Retro\86Box\roms"', '-A', '"D:\Retro\86Box\assets"',
           '-L', "`"$log`"", '-N', '--automation', "tcp:$Port", '--automation-hold')
    $p = Start-Process -FilePath $exe -ArgumentList $a -PassThru
    $p.Id | Set-Content $pidFile
    "started $($p.Id) on $VmDir, port $Port"
    if (-not $Steps) { return }
}

# --- socket ---------------------------------------------------------------
function Connect-86Box {
    $tokFile = Join-Path $VmDir 'automation.token'
    $t0 = Get-Date
    while (-not (Test-Path $tokFile)) {
        if (((Get-Date) - $t0).TotalSeconds -gt 30) { throw "no token file in $VmDir" }
        Start-Sleep -Milliseconds 200
    }
    $token = (Get-Content $tokFile -Raw).Trim()
    $client = $null
    while (-not $client) {
        try { $client = New-Object System.Net.Sockets.TcpClient('127.0.0.1', $Port) }
        catch { if (((Get-Date) - $t0).TotalSeconds -gt 30) { throw }; Start-Sleep -Milliseconds 200 }
    }
    $s = $client.GetStream()
    $c = [pscustomobject]@{
        Client = $client
        Reader = New-Object System.IO.StreamReader($s, [System.Text.Encoding]::ASCII)
        Writer = New-Object System.IO.StreamWriter($s, [System.Text.Encoding]::ASCII)
    }
    $c.Writer.NewLine = "`n"; $c.Writer.AutoFlush = $true
    $r = Send-86Box $c "auth $token"
    if (-not $r.ok) { throw "auth failed" }
    $c
}
function Send-86Box($c, [string]$Line) {
    $c.Writer.WriteLine($Line)
    $c.Reader.ReadLine() | ConvertFrom-Json
}
function Get-Text($c) {
    $r = Send-86Box $c 'text'
    if (-not $r.ok) { return @("(no text screen: $($r.error))") }
    foreach ($hex in $r.chars) {
        $sb = New-Object System.Text.StringBuilder
        for ($i = 0; $i -lt $hex.Length; $i += 2) {
            $b = [Convert]::ToByte($hex.Substring($i, 2), 16)
            if ($b -lt 32 -or $b -gt 126) { $b = 32 }
            [void]$sb.Append([char]$b)
        }
        $sb.ToString().TrimEnd()
    }
}

# US layout, set 1. Shifted characters carry 0x1000.
$scan = @{}
$plain = "1234567890-=" ; $codes = 2..13
for ($i = 0; $i -lt $plain.Length; $i++) { $scan[[string]$plain[$i]] = $codes[$i] }
$shifted = "!@#$%^&*()_+"
for ($i = 0; $i -lt $shifted.Length; $i++) { $scan[[string]$shifted[$i]] = 0x1000 + $codes[$i] }
$rows = @(@("qwertyuiop[]", 0x10), @("asdfghjkl;'``", 0x1E), @("zxcvbnm,./", 0x2C))
$rowsS = @(@("QWERTYUIOP{}", 0x10), @('ASDFGHJKL:"~', 0x1E), @("ZXCVBNM<>?", 0x2C))
foreach ($r in $rows)  { for ($i = 0; $i -lt $r[0].Length; $i++) { $scan[[string]$r[0][$i]] = $r[1] + $i } }
foreach ($r in $rowsS) { for ($i = 0; $i -lt $r[0].Length; $i++) { $scan[[string]$r[0][$i]] = 0x1000 + $r[1] + $i } }
$scan['\'] = 0x2B; $scan['|'] = 0x102B; $scan[' '] = 0x39

function Send-Text($c, [string]$Text) {
    foreach ($ch in $Text.ToCharArray()) {
        $k = $scan[[string]$ch]
        if ($null -eq $k) { throw "can't type '$ch'" }
        $code = $k -band 0xFFF
        if ($k -band 0x1000) {
            [void](Send-86Box $c ("key down 0x2a 0x{0:x}" -f $code)); [void](Send-86Box $c "step 40")
            [void](Send-86Box $c ("key up 0x{0:x} 0x2a" -f $code)); [void](Send-86Box $c "step 40")
        } else {
            [void](Send-86Box $c ("key down 0x{0:x}" -f $code)); [void](Send-86Box $c "step 40")
            [void](Send-86Box $c ("key up 0x{0:x}" -f $code)); [void](Send-86Box $c "step 40")
        }
    }
}
function Send-Key($c, [int]$code) {
    [void](Send-86Box $c ("key down 0x{0:x}" -f $code)); [void](Send-86Box $c "step 40")
    [void](Send-86Box $c ("key up 0x{0:x}" -f $code)); [void](Send-86Box $c "step 40")
}
function Show-Text($c) { $n = 0; foreach ($r in (Get-Text $c)) { '{0,2}|{1}' -f $n, $r; $n++ } }

$c = Connect-86Box
try {
    foreach ($s in $Steps) {
        if ($s -eq '!text') { Show-Text $c }
        elseif ($s -like '!type *') { Send-Text $c $s.Substring(6) }
        elseif ($s -eq '!enter') { Send-Key $c 0x1C }
        elseif ($s -like '!key *') { Send-Key $c ([Convert]::ToInt32($s.Substring(5).Trim(), 16)) }
        elseif ($s -like '!do *') {
            # cls, the command, then its screen (non-empty lines)
            foreach ($t in @('cls', $s.Substring(4))) {
                Send-Text $c $t; Send-Key $c 0x1C
                $t0 = Get-Date
                do {
                    [void](Send-86Box $c 'step 300')
                    $last = (Get-Text $c | Where-Object { $_ -ne '' } | Select-Object -Last 1)
                } until (($last -match '^[A-Z]:\\[^>]*>$') -or ((Get-Date) - $t0).TotalSeconds -gt 60)
            }
            Get-Text $c | Where-Object { $_ -ne '' } | ForEach-Object { "  $_" }
        }
        elseif ($s -like '!cmd *') {
            Send-Text $c $s.Substring(5); Send-Key $c 0x1C
            # the prompt ("X:\...>") back on the last non-empty line
            $t0 = Get-Date
            do {
                [void](Send-86Box $c 'step 300')
                $last = (Get-Text $c | Where-Object { $_ -ne '' } | Select-Object -Last 1)
            } until (($last -match '^[A-Z]:\\[^>]*>$') -or ((Get-Date) - $t0).TotalSeconds -gt 60)
        }
        elseif ($s -eq '!log') { (Send-86Box $c 'log 0 65536').text }
        else {
            $r = Send-86Box $c $s
            "$s -> $($r | ConvertTo-Json -Compress -Depth 3)"
        }
    }
} finally { $c.Client.Close() }
