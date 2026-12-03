# bench/run-baseline.ps1 — 跑基准矩阵，输出 CSV
#
# 用法：
#   .\bench\run-baseline.ps1 -Out bench/baseline.csv
#   .\bench\run-baseline.ps1 -Out bench/after.csv -SkipBuild
#
# 矩阵（每个格子只测一个 API，输入由参数完全决定）：
#   ops ∈ {100, 1k, 10k, 100k} × processes ∈ {1..8} × concurrency ∈ {0.2,0.5,1.0}
#   × model ∈ {register,counter,set,queue} × mode ∈ {check,minimize,visualize}
#
# 100k 只跑串行与 8 进程两档：并发度在 100k 上会让 generate_consistent 自己
# 变成主要成本，测出来的不是被测 API。
param(
  [string]$Out = "bench/baseline.csv",
  [switch]$SkipBuild,
  [string]$Target = "native"
)

$ErrorActionPreference = "Stop"
$env:MOON_HOME = "D:\code\moonbit\audit\toolchain\1.0.0-rc1"
$env:Path = "$env:MOON_HOME\bin;" + $env:Path

$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $root

if (-not $SkipBuild) {
  moon build --release --target $Target | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "build failed" }
}

$bench = Join-Path $root "_build\$Target\release\build\bench\bench.exe"
if (-not (Test-Path $bench)) { throw "missing $bench" }

$rows = New-Object System.Collections.Generic.List[string]
$rows.Add("mode,model,processes,ops,conc,seed,kind,reps,hist_ops,total_ms,per_iter_ms,verdict,witness")

function Run-Cell([string]$mode, [string]$model, [int]$p, [int]$n, [int]$conc, [int]$seed, [int]$reps, [string]$kind) {
  $per = [math]::Max(1, [int]($n / $p))
  $line = & $bench $mode $model $p $per $conc $seed $reps $kind 2>$null
  if ($LASTEXITCODE -eq 0 -and $line) {
    $script:rows.Add($line)
    Write-Host $line
  } else {
    Write-Host "SKIP $mode $model p=$p n=$n c=$conc $kind"
  }
}

$models = @("register", "counter", "set", "queue")
$concs = @(20, 50, 100)
$procset = @(1, 2, 4, 8)

foreach ($n in @(100, 1000)) {
  foreach ($m in $models) {
    foreach ($c in $concs) {
      foreach ($p in $procset) {
        foreach ($mode in @("check", "visualize")) {
          Run-Cell $mode $m $p $n $c 42 3 "consistent"
        }
      }
    }
  }
}

foreach ($n in @(1000)) {
  foreach ($m in $models) {
    foreach ($c in @(50)) {
      foreach ($p in @(1, 4)) {
        Run-Cell "check" $m $p $n $c 42 1 "inject"
      }
    }
  }
}

foreach ($n in @(10000)) {
  foreach ($m in $models) {
    foreach ($c in @(20, 50, 100)) {
      foreach ($p in @(1, 8)) {
        foreach ($mode in @("check", "visualize")) {
          Run-Cell $mode $m $p $n $c 42 1 "consistent"
        }
      }
    }
  }
}

foreach ($n in @(100000)) {
  foreach ($m in @("register", "queue")) {
    foreach ($c in @(20, 100)) {
      foreach ($p in @(1, 8)) {
        Run-Cell "check" $m $p $n $c 42 1 "consistent"
      }
    }
  }
}

$rows | Set-Content -Encoding utf8 $Out
Write-Host "wrote $Out ($($rows.Count - 1) rows)"
