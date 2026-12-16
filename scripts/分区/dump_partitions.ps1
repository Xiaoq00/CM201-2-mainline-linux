<#
  机顶盒原厂分区备份脚本（只读操作）
  目标设备：CM201-2 / Hi3798MV300 / eMMC 7.29GB
  原理：在盒子内 dd 出分区 -> adb pull 到本地 -> 删除临时文件
  红线：只读 /dev/block/mmcblk0p*，绝不写任何分区
  生成：2026-12-12
#>
param(
    [string]$Adb    = 'D:\封存代码\备份\U盘固件_机顶盒\刷机现场_2026-12-12\tools\platform-tools\adb.exe',
    [string]$Serial = '192.168.1.123:5555',
    [string]$OutDir = 'D:\封存代码\备份\U盘固件_机顶盒\刷机现场_2026-12-12\原厂分区备份',
    [string[]]$Only = @(),
    [switch]$WithHash
)

$ErrorActionPreference = 'Stop'

# 分区表来自 /proc/partitions（单位 KB）
$parts = @(
    @{ n = 1;  name = 'fastboot';    kb = 4096    },
    @{ n = 2;  name = 'bootargs';    kb = 4096    },
    @{ n = 3;  name = 'recovery';    kb = 12288   },
    @{ n = 4;  name = 'deviceinfo';  kb = 4096    },
    @{ n = 5;  name = 'baseparam';   kb = 8192    },
    @{ n = 6;  name = 'pqparam';     kb = 8192    },
    @{ n = 7;  name = 'logo';        kb = 20480   },
    @{ n = 8;  name = 'logobak';     kb = 20480   },
    @{ n = 9;  name = 'fastplay';    kb = 35840   },
    @{ n = 10; name = 'fastplaybak'; kb = 35840   },
    @{ n = 11; name = 'ystinfo';     kb = 10240   },
    @{ n = 12; name = 'kernel';      kb = 40960   },
    @{ n = 13; name = 'misc';        kb = 20480   },
    @{ n = 14; name = 'trustedcore'; kb = 40960   },
    @{ n = 15; name = 'backup';      kb = 819200  },
    @{ n = 16; name = 'system';      kb = 1024000 },
    @{ n = 17; name = 'cache';       kb = 819200  },
    @{ n = 18; name = 'private';     kb = 51200   },
    @{ n = 19; name = 'securestore'; kb = 8192    },
    @{ n = 20; name = 'userdata';    kb = 4483072 }
)

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$stageDir = 'C:\temp_adb'
New-Item -ItemType Directory -Force -Path $stageDir | Out-Null
$logPath = Join-Path $OutDir 'dump_log.csv'
$rows = @()

foreach ($p in $parts) {
    if ($Only.Count -gt 0 -and $Only -notcontains $p.name) { continue }

    $dev   = "/dev/block/mmcblk0p$($p.n)"
    $tmp   = "/data/local/tmp/dump_p$($p.n).img"
    $local = Join-Path $OutDir ("p{0:d2}_{1}.img" -f $p.n, $p.name)
    $want  = [int64]$p.kb * 1024

    Write-Host ("==> p{0} {1}  ({2:N1} MB)" -f $p.n, $p.name, ($want / 1MB))

    # 盒子内先看剩余空间够不够
    & $Adb -s $Serial shell "rm -f $tmp" | Out-Null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    # 注意：这台的 busybox dd 不认 bs=1M，必须写数字，否则退化成 512B 块，慢 40 倍
    & $Adb -s $Serial shell "busybox dd if=$dev of=$tmp bs=1048576 2>/dev/null" | Out-Null
    # adb 的 Windows 版对中文目标路径会偶发 "No such file or directory"，先落到英文临时目录再搬
    $stage = Join-Path $stageDir ("p{0:d2}.img" -f $p.n)
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Force }
    & $Adb -s $Serial pull $tmp $stage 2>&1 | Out-Null
    if (Test-Path -LiteralPath $stage) { Move-Item -LiteralPath $stage -Destination $local -Force }
    & $Adb -s $Serial shell "rm -f $tmp" | Out-Null
    $sw.Stop()

    if (-not (Test-Path $local)) {
        $rows += [pscustomobject]@{ Part = "p$($p.n)"; Name = $p.name; Bytes = 0; Expect = $want; OK = $false; Sec = [math]::Round($sw.Elapsed.TotalSeconds,1); Sha256 = '' }
        Write-Warning "  !! 拉取失败"
        continue
    }

    $size = (Get-Item $local).Length
    $ok   = ($size -eq $want)
    $hash = ''
    if ($WithHash) { $hash = (Get-FileHash -LiteralPath $local -Algorithm SHA256).Hash }

    $rows += [pscustomobject]@{
        Part = "p$($p.n)"; Name = $p.name; Bytes = $size; Expect = $want; OK = $ok
        Sec = [math]::Round($sw.Elapsed.TotalSeconds,1); Sha256 = $hash
    }
    Write-Host ("    {0}  {1:N0}/{2:N0} 字节  {3}s" -f $(if($ok){'OK'}else{'SIZE-MISMATCH'}), $size, $want, [math]::Round($sw.Elapsed.TotalSeconds,1))
}

$rows | Export-Csv -LiteralPath $logPath -NoTypeInformation -Encoding UTF8
Write-Host "`n日志: $logPath"
