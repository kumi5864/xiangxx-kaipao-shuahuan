#requires -Version 5.1
# UI 自测桩：不抓图、不 OCR、不访问任何真实窗口。
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [int]$IntervalMs = 1500,
    [string]$LogPath = ''
)
Start-Sleep -Seconds 30
exit 0
