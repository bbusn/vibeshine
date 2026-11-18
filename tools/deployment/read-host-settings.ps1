# The installed server's settings that bear on encoding and transport, to know
# what a new build would run with on this PC. Only setting names matching the
# list below are printed; credentials live in another file and are not read.
# The folder is readable by administrators only, so this runs through the
# administrator window.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\migration-common.ps1"
$installation='C:\Program Files\MoonlightMic'
Assert-Installation $installation
$wanted='^(encoder|adapter_name|output_name|capture|hevc_mode|av1_mode|min_threads|sw_|nvenc_|qsv_|amd_|vt_|vaapi_|fec_|qp|max_bitrate|min_fps|minimum_fps|dd_|host_|video_|stream_|audio_|virtual_|headless|double_refreshrate|frame_|wgc_|lan_encryption|wan_encryption|ping_timeout|channels|upnp|origin_web_ui_allowed|address_family)'
$found=[ordered]@{}
foreach($line in Get-Content "$installation\config\sunshine.conf" -Encoding UTF8) {
    if($line -match '^\s*([A-Za-z0-9_]+)\s*=\s*(.*)$') {
        $key=$Matches[1]
        $value=$Matches[2].Trim()
        if($key -match $wanted){$found[$key]=$value}
    }
}
$found|ConvertTo-Json
