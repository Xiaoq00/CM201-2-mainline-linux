<#
  定时往串口桥的命令文件里写 hex:03 (Ctrl+C)，用于开机抢 U-Boot 提示符
  用法: pwsh -File uart_spam.ps1 -Cmd <cmd文件> -Seconds 240 -IntervalMs 120
#>
param(
    [Parameter(Mandatory)][string]$Cmd,
    [int]$Seconds = 240,
    [int]$IntervalMs = 120
)
$end = (Get-Date).AddSeconds($Seconds)
while ((Get-Date) -lt $end) {
    try {
        Set-Content -LiteralPath $Cmd -Value 'hex:03' -Encoding ASCII -NoNewline -ErrorAction Stop
    } catch {}
    Start-Sleep -Milliseconds $IntervalMs
}
