# 09_hotspot_check.ps1 —— Windows 侧只读检查（不做任何修改）
#
# 用法: 右键 → 使用 PowerShell 运行
#       或在 PowerShell 里: powershell -ExecutionPolicy Bypass -File .\09_hotspot_check.ps1
#
# 全部是查询命令，不改系统设置。

$ErrorActionPreference = 'SilentlyContinue'

function Section($t) {
    Write-Host ""
    Write-Host ("=" * 58) -ForegroundColor DarkGray
    Write-Host " $t" -ForegroundColor Cyan
    Write-Host ("=" * 58) -ForegroundColor DarkGray
}

Section "1. 网卡清单"
Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, LinkSpeed -AutoSize

Section "2. IPv4 地址"
Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -ne '127.0.0.1' } |
    Format-Table InterfaceAlias, IPAddress, PrefixLength -AutoSize

Section "3. 网络配置文件"
Get-NetConnectionProfile |
    Format-Table Name, InterfaceAlias, NetworkCategory -AutoSize

Section "4. 无线网卡能力"
$drv = netsh wlan show drivers
$hosted = $drv | Select-String -Pattern "Hosted network"
if ($hosted) {
    Write-Host $hosted.ToString().Trim()
} else {
    Write-Host "  查不到承载网络信息（新版 Windows 走 WiFi Direct，属正常）"
}
$wifi = Get-NetAdapter -Physical | Where-Object { $_.PhysicalMediaType -match 'Native 802.11' }
if ($wifi) {
    Write-Host "  物理无线网卡:" -ForegroundColor Green
    $wifi | Format-Table Name, InterfaceDescription, Status -AutoSize
} else {
    Write-Host "  未检测到物理无线网卡（可能是有线连接）" -ForegroundColor Yellow
}

Section "5. 移动热点状态"
netsh wlan show hostednetwork

Section "6. ICS 服务状态"
Get-Service SharedAccess | Format-Table Name, Status, StartType -AutoSize
if ((Get-Service SharedAccess).Status -ne 'Running') {
    Write-Host "  注意: SharedAccess 未运行，ICS 无法工作" -ForegroundColor Yellow
}

Section "7. 当前共享配置（注册表）"
$base = "HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters"
$found = $false
Get-ChildItem $base -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d+$' } | ForEach-Object {
    $key = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
    if ($key.ScopeAddresses -or $key.Type) {
        $found = $true
        Write-Host ("  接口索引 {0}: Type={1}  Scope={2}" -f $_.PSChildName, $key.Type, ($key.ScopeAddresses -join ','))
    }
}
if (-not $found) {
    Write-Host "  暂无共享配置（说明 ICS 还没开过）"
}

Section "8. 热点网段设备（若热点已开）"
$hotspot = Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -like '192.168.137.*' }
if ($hotspot) {
    Write-Host ("  热点网卡: {0} = {1}" -f $hotspot.InterfaceAlias, $hotspot.IPAddress) -ForegroundColor Green
    $arp = Get-NetNeighbor -InterfaceAlias $hotspot.InterfaceAlias -ErrorAction SilentlyContinue |
        Where-Object { $_.State -eq 'Reachable' -and $_.LinkLayerAddress -ne 'FF-FF-FF-FF-FF-FF' }
    if ($arp) {
        Write-Host "  已连设备:" -ForegroundColor Green
        $arp | Format-Table IPAddress, LinkLayerAddress, State -AutoSize
    } else {
        Write-Host "  暂无设备连接" -ForegroundColor Yellow
    }
} else {
    Write-Host "  未检测到 192.168.137.x 网段 → 移动热点没开" -ForegroundColor Yellow
}

Section "9. 判定与下一步"
$authOk = $false
try {
    $r = Invoke-WebRequest -Uri "http://connectivitycheck.gstatic.com/generate_204" -UseBasicParsing -TimeoutSec 8
    if ($r.StatusCode -eq 204 -or $r.StatusCode -eq 200) { $authOk = $true }
} catch {
    if ($_.Exception.Response.StatusCode.value__ -eq 204) { $authOk = $true }
}

if ($authOk -and $hotspot) {
    Write-Host "  ✅ 已认证 + 热点已开，可以让同学连了" -ForegroundColor Green
    Write-Host "     同学连上后打开 http://neverssl.com 验证（不该出现登录页）"
} elseif ($authOk) {
    Write-Host "  ⏳ 已认证，热点未开" -ForegroundColor Yellow
    Write-Host "     设置 → 网络和 Internet → 移动热点"
    Write-Host "     「共享我的以下 Internet 连接」选 WLAN → 打开"
} else {
    Write-Host "  ❌ 当前未认证，先完成校园网认证" -ForegroundColor Red
}

Write-Host ""
Write-Host "详细步骤见 docs/09_HOTSPOT_GUIDE.md" -ForegroundColor DarkGray
