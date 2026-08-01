# =============================================================
# DeepSeek 托盘监控 (Windows 10)
# 右下角托盘图标监控 DeepSeek API 服务状态与账户余额
# 依赖：仅系统自带 PowerShell / .NET，无需安装任何东西
# =============================================================

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ---------- 基础设置 ----------
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$configPath = Join-Path $scriptDir 'config.json'
$logPath = Join-Path $scriptDir 'logs'
$logFile = Join-Path $logPath ("monitor-" + (Get-Date -Format 'yyyyMMdd') + ".log")

if (-not (Test-Path $logPath)) { New-Item -ItemType Directory -Path $logPath | Out-Null }

function Write-Log {
    param([string]$Message)
    $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    try { Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8 } catch {}
}

# 读取配置
$config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$apiKey = $config.api_key
$apiBase = $config.api_base
$pollSeconds = [int]$config.poll_interval_seconds
$lowThreshold = [double]$config.low_balance_threshold

if (-not $apiKey) {
    Write-Log 'config.json 中没有 api_key，无法启动'
    [System.Windows.Forms.MessageBox]::Show('config.json 中缺少 api_key', 'DeepSeek 监控', 'OK', 'Error') | Out-Null
    exit 1
}

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ---------- 状态 ----------
$script:lastStatus = 'unknown'   # ok / warning / error
$script:lastDetail = '正在启动...'
$script:lastCheck = $null
$script:lastError = $null
$script:lastBalance = $null
$script:lastInfo = $null
$script:autoStart = $false

# 单实例锁
$script:mutex = New-Object System.Threading.Mutex($false, 'DeepSeekMonitorMutex')
if (-not $script:mutex.WaitOne(0)) {
    Write-Log '已有一个监控实例在运行，本次启动退出'
    exit 0
}

# ---------- 开机自启 ----------
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$runValueName = 'DeepSeekMonitor'
$launcherPath = Join-Path $scriptDir 'start-monitor.bat'

function Test-AutoStart {
    $v = Get-ItemProperty -Path $runKey -Name $runValueName -ErrorAction SilentlyContinue
    return [bool]$v -and $v.$runValueName
}

function Set-AutoStart {
    param([bool]$Enable)
    if ($Enable) {
        New-ItemProperty -Path $runKey -Name $runValueName -Value ('"{0}"' -f $launcherPath) -PropertyType String -Force | Out-Null
    } else {
        Remove-ItemProperty -Path $runKey -Name $runValueName -ErrorAction SilentlyContinue
    }
    $script:autoStart = Test-AutoStart
}

# ---------- 图标生成 ----------
function New-StatusIcon {
    param([string]$ColorName)
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    $color = switch ($ColorName) {
        'green'   { [System.Drawing.Color]::FromArgb(46, 204, 113) }
        'yellow'  { [System.Drawing.Color]::FromArgb(243, 156, 18) }
        'red'     { [System.Drawing.Color]::FromArgb(231, 76, 60) }
        default   { [System.Drawing.Color]::FromArgb(150, 150, 150) }
    }

    $brush = New-Object System.Drawing.SolidBrush $color
    $g.FillEllipse($brush, 4, 4, 24, 24)

    # 中间写一个 "D" 字
    $font = New-Object System.Drawing.Font 'Arial', 12, ([System.Drawing.FontStyle]::Bold)
    $textBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $rect = New-Object System.Drawing.RectangleF 0, 1, 32, 30
    $g.DrawString('D', $font, $textBrush, $rect, $sf)

    $g.Dispose(); $brush.Dispose(); $font.Dispose(); $textBrush.Dispose(); $sf.Dispose()
    $icon = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
    $bmp.Dispose()
    return $icon
}

# ---------- 状态检查 ----------
function Update-Status {
    param([bool]$NotifyChange = $true)

    $headers = @{ Authorization = "Bearer $apiKey"; Accept = 'application/json' }
    $now = Get-Date

    try {
        # 1) 余额
        $balance = Invoke-RestMethod -Uri "$apiBase/user/balance" -Headers $headers -TimeoutSec 20
        # 2) 模型列表（服务可用性）
        $models = Invoke-RestMethod -Uri "$apiBase/models" -Headers $headers -TimeoutSec 20

        if (-not $balance.balance_infos -or $balance.balance_infos.Count -eq 0) {
            throw '余额接口返回为空'
        }

        $info = $balance.balance_infos[0]
        $total = 0.0
        try { $total = [double]$info.total_balance } catch { $total = 0.0 }
        $currency = [string]$info.currency

        $modelCount = 0
        try { $modelCount = @($models.data).Count } catch { $modelCount = 0 }

        $script:lastBalance = $total
        $script:lastCheck = $now
        $script:lastError = $null

        $modelText = if ($modelCount -gt 0) { "可用模型 $modelCount 个" } else { '模型列表为空' }
        $script:lastInfo = $balance

        $g = if ($info.granted_balance) { "赠送 ¥$($info.granted_balance) " } else { '' }
        $t = if ($info.topped_up_balance) { "充值 ¥$($info.topped_up_balance)" } else { '' }
        if ($total -le $lowThreshold) {
            $newStatus = 'warning'
            $script:lastDetail = "余额 ¥$total（$g$t）· 低于阈值 ¥$lowThreshold · $modelText"
        } else {
            $newStatus = 'ok'
            $script:lastDetail = "余额 ¥$total（$g$t）· 服务正常 · $modelText"
        }

        Write-Log "检查成功: $($script:lastDetail)"
    } catch {
        $script:lastCheck = $now
        $script:lastError = $_.Exception.Message
        $newStatus = 'error'
        $script:lastDetail = "服务异常：$($script:lastError)"
        Write-Log "检查失败: $($script:lastError)"
    }

    # 状态变化时弹通知
    $changed = ($newStatus -ne $script:lastStatus)
    $script:lastStatus = $newStatus
    Update-Tray ($NotifyChange -and $changed)
}

# ---------- 更新托盘 ----------
function Update-Tray {
    param([bool]$Notify)

    $color = switch ($script:lastStatus) {
        'ok'      { 'green' }
        'warning' { 'yellow' }
        'error'   { 'red' }
        default   { 'gray' }
    }

    $oldIcon = $script:notify.Icon
    $script:notify.Icon = New-StatusIcon $color
    if ($oldIcon) { $oldIcon.Dispose() }

    $statusText = switch ($script:lastStatus) {
        'ok'      { '正常' }
        'warning' { '余额不足预警' }
        'error'   { '服务异常' }
        default   { '启动中' }
    }
    $checkText = if ($script:lastCheck) { "上次检查 $($script:lastCheck.ToString('HH:mm:ss'))" } else { '尚未检查' }
    $tooltip = "DeepSeek $statusText · $($script:lastDetail) · $checkText"
    if ($tooltip.Length -gt 60) { $tooltip = $tooltip.Substring(0, 60) }
    $script:notify.Text = $tooltip

    $script:menuRefresh.Text = '立即刷新'
    $script:menuDetail.Text = '显示余额详情'
    $script:menuAutoStart.Text = if ($script:autoStart) { '开机自启：已开启' } else { '开机自启：已关闭' }

    if ($Notify -and $script:lastCheck) {
        $script:notify.BalloonTipTitle = "DeepSeek $statusText"
        $script:notify.BalloonTipText = $script:lastDetail
        $script:notify.BalloonTipIcon = if ($script:lastStatus -eq 'error') { 'Error' } elseif ($script:lastStatus -eq 'warning') { 'Warning' } else { 'Info' }
        $script:notify.ShowBalloonTip(8000)
    }
}

function Show-Detail {
    $balance = $script:lastInfo
    if (-not $balance) {
        $script:notify.BalloonTipTitle = 'DeepSeek 监控'
        $script:notify.BalloonTipText = '还没有获取到数据，请稍候或点击“立即刷新”'
        $script:notify.ShowBalloonTip(5000)
        return
    }

    $lines = @()
    $lines += "账户可用：$($balance.is_available)"
    foreach ($b in $balance.balance_infos) {
        $lines += "{0}：总额 ¥{1} | 赠送 ¥{2} | 充值 ¥{3}" -f $b.currency, $b.total_balance, $b.granted_balance, $b.topped_up_balance
    }
    if ($script:lastError) { $lines += "最近错误：$($script:lastError)" }
    $lines += "上次检查：$($script:lastCheck)"
    $script:notify.BalloonTipTitle = 'DeepSeek 余额详情'
    $script:notify.BalloonTipText = ($lines -join "`n")
    $script:notify.BalloonTipIcon = 'Info'
    $script:notify.ShowBalloonTip(10000)
}

# ---------- 托盘界面 ----------
$script:notify = New-Object System.Windows.Forms.NotifyIcon
$script:notify.Icon = New-StatusIcon 'gray'
$script:notify.Visible = $true
$script:notify.Text = 'DeepSeek 监控启动中...'

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$script:menuRefresh = New-Object System.Windows.Forms.ToolStripMenuItem('立即刷新')
$script:menuDetail = New-Object System.Windows.Forms.ToolStripMenuItem('显示余额详情')
$script:menuAutoStart = New-Object System.Windows.Forms.ToolStripMenuItem('开机自启：已关闭')
$menuConsole = New-Object System.Windows.Forms.ToolStripMenuItem('打开 DeepSeek 控制台')
$menuExit = New-Object System.Windows.Forms.ToolStripMenuItem('退出')

$script:menuRefresh.add_Click({ Update-Status })
$script:menuDetail.add_Click({ Show-Detail })
$script:menuAutoStart.add_Click({
    Set-AutoStart (-not $script:autoStart)
    Update-Tray $false
})
$menuConsole.add_Click({ Start-Process 'https://platform.deepseek.com' })
$menuExit.add_Click({
    $script:notify.Visible = $false
    $script:notify.Dispose()
    $form.Close()
})

[void]$menu.Items.Add($script:menuRefresh)
[void]$menu.Items.Add($script:menuDetail)
[void]$menu.Items.Add($script:menuAutoStart)
[void]$menu.Items.Add($menuConsole)
[void]$menu.Items.Add($menuExit)
$script:notify.ContextMenuStrip = $menu

$script:autoStart = Test-AutoStart

# ---------- 主循环 ----------
$form = New-Object System.Windows.Forms.Form
$form.WindowState = 'Minimized'
$form.ShowInTaskbar = $false
$form.FormBorderStyle = 'None'

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $pollSeconds * 1000
$timer.add_Tick({ Update-Status })
$timer.Start()

Update-Status $false
Write-Log '监控已启动'
$script:notify.BalloonTipTitle = 'DeepSeek 监控已启动'
$script:notify.BalloonTipText = "每 $pollSeconds 秒检查一次服务状态和余额"
$script:notify.BalloonTipIcon = 'Info'
$script:notify.ShowBalloonTip(5000)

[System.Windows.Forms.Application]::Run($form)

$timer.Stop()
$script:notify.Dispose()
$script:mutex.ReleaseMutex()
