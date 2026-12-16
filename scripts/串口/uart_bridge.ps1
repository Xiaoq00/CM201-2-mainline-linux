<#
  串口桥：常驻读串口 -> 写日志；同时轮询命令文件 -> 往串口发数据
  用法：
    pwsh -File uart_bridge.ps1 -Port COM4 -Log C:\...\uart.log -Cmd C:\...\uart_cmd.txt
  发送：
    往 Cmd 文件写入  hex:03         -> 发送 0x03 (Ctrl+C)
                     text:printenv   -> 发送 "printenv" + 回车
  停止：
    创建同目录的 uart_stop.flag 文件
  说明：串口被本进程独占，别的程序不要再开同一个口。
#>
param(
    [string]$Port = 'COM4',
    [int]$Baud = 115200,
    [Parameter(Mandatory)][string]$Log,
    [Parameter(Mandatory)][string]$Cmd
)

$ErrorActionPreference = 'Continue'
$stopFlag = Join-Path (Split-Path -Parent $Cmd) 'uart_stop.flag'
Remove-Item -LiteralPath $stopFlag -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Log) | Out-Null

$enc = New-Object System.Text.UTF8Encoding($false)
$fs  = [System.IO.File]::Open($Log, 'Append', 'Write', 'ReadWrite')
$sw  = New-Object System.IO.StreamWriter($fs, $enc)
$sw.AutoFlush = $true

function Write-Log([string]$s) {
    $sw.Write($s)
}

$sp = $null
while (-not (Test-Path -LiteralPath $stopFlag)) {
    if ($null -eq $sp -or -not $sp.IsOpen) {
        try {
            if ($null -ne $sp) { $sp.Dispose() }
            $sp = New-Object System.IO.Ports.SerialPort $Port,$Baud,'None',8,'One'
            $sp.ReadTimeout = 200
            $sp.WriteTimeout = 1000
            $sp.DtrEnable = $false
            $sp.RtsEnable = $false
            $sp.Open()
            Write-Log "`r`n===== [bridge] $Port opened at $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') =====`r`n"
        } catch {
            Start-Sleep -Milliseconds 800
            continue
        }
    }

    try {
        $chunk = $sp.ReadExisting()
        if ($chunk -and $chunk.Length -gt 0) { Write-Log $chunk }
    } catch {
        try { $sp.Close() } catch {}
    }

    if (Test-Path -LiteralPath $Cmd) {
        try {
            $line = (Get-Content -LiteralPath $Cmd -Raw -ErrorAction Stop).Trim()
            Remove-Item -LiteralPath $Cmd -Force -ErrorAction SilentlyContinue
            if ($line) {
                if ($line -like 'hex:*') {
                    $hex = $line.Substring(4) -replace '[^0-9A-Fa-f]',''
                    $bytes = for ($i = 0; $i -lt $hex.Length; $i += 2) { [Convert]::ToByte($hex.Substring($i,2),16) }
                    $sp.Write([byte[]]$bytes, 0, $bytes.Count)
                    Write-Log "`r`n[bridge] TX hex $hex`r`n"
                }
                elseif ($line -like 'text:*') {
                    $t = $line.Substring(5)
                    $sp.Write($t + "`r")
                    Write-Log "`r`n[bridge] TX text '$t'`r`n"
                }
            }
        } catch {
            Write-Log "`r`n[bridge] CMD ERR $($_.Exception.Message)`r`n"
        }
    }

    Start-Sleep -Milliseconds 60
}

try { if ($sp -and $sp.IsOpen) { $sp.Close() } } catch {}
if ($sp) { $sp.Dispose() }
Write-Log "`r`n===== [bridge] closed at $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') =====`r`n"
$sw.Dispose()
