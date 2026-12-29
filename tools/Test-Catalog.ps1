<# Checks catalog/*.json against docs/SCHEMA.md. Exit code 1 if anything is wrong. Changes nothing. #>
param([string[]]$Area, [string]$Dir = "$PSScriptRoot\..\catalog")
$ErrorActionPreference = 'Stop'
$errors = [Collections.Generic.List[string]]::new()
$ids = @{}; $targets = @{}; $count = 0; $rejected = 0
# Turning these off leaves a PC that does not boot, sign in or reach the network.
$vital = 'RpcSs','RpcEptMapper','DcomLaunch','LSM','SamSs','Power','PlugPlay','ProfSvc','Schedule','EventLog','EventSystem','BFE','CryptSvc','Dhcp','Dnscache','nsi','NlaSvc','netprofm','UserManager','gpsvc','CoreMessagingRegistrar','BrokerInfrastructure','SystemEventsBroker','StateRepository','AppXSvc','Winmgmt','AudioSrv','AudioEndpointBuilder','WlanSvc','Wcmsvc','TrustedInstaller','KeyIso','VaultSvc','ShellHWDetection','Themes','FontCache','TextInputManagementService','TimeBrokerSvc','StorSvc','DispBrokerDesktopSvc','DeviceInstall','sppsvc','ClipSVC','Appinfo','NgcSvc','NgcCtnrSvc','TokenBroker','wlidsvc','LicenseManager','camsvc','cbdhsvc','mpssvc','DeviceAssociationService'
$procs = @{}
$procFile = "$PSScriptRoot\..\engine\procedures.ps1"
if (Test-Path $procFile) { [regex]::Matches((Get-Content $procFile -Raw), "(?m)^\s*'([\w-]+)'\s*=\s*@\{") | ForEach-Object { $procs[$_.Groups[1].Value] = 1 } }

function Bad($where, $what) { $script:errors.Add("$where`: $what") }
function Has($o, $n) { $null -ne $o -and $null -ne $o.PSObject.Properties[$n] }
function Only($where, $o, [string[]]$allowed) { foreach ($p in $o.PSObject.Properties.Name) { if ($p -notin $allowed) { Bad $where "unknown field '$p'" } } }
function Text2($where, $o, $n, [bool]$required) {
    if (-not (Has $o $n)) { if ($required) { Bad $where "missing $n" }; return }
    foreach ($l in 'en', 'es') { if (-not ($o.$n.$l -is [string]) -or -not $o.$n.$l.Trim()) { Bad $where "$n.$l is empty" } }
    if ("$($o.$n.en)$($o.$n.es)" -match "Ã|Â|\uFFFD") { Bad $where "$n has broken characters" }
}
function Builds($where, $o) {
    if (-not (Has $o 'builds')) { return }
    Only "$where builds" $o.builds 'min', 'max'
    foreach ($e in 'min', 'max') { if ((Has $o.builds $e) -and ($o.builds.$e -lt 10240 -or $o.builds.$e -gt 99999)) { Bad $where "builds.$e is not a build number" } }
}

foreach ($f in Get-ChildItem $Dir -Filter *.json) {
    try { $doc = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json } catch { Bad $f.Name "not valid JSON: $($_.Exception.Message)"; continue }
    if ($doc.area -ne $f.BaseName) { Bad $f.Name "area must be '$($f.BaseName)'" }
    Only $f.Name $doc 'area', 'title', 'entries', 'rejected'
    Text2 $f.Name $doc 'title' $true
    foreach ($e in $doc.entries) {
        $count++; $w = [string]$e.id
        if ($w -cnotmatch "^$([regex]::Escape($f.BaseName))\.[a-z0-9]+(-[a-z0-9]+)*$") { Bad "$($f.Name) '$w'" 'id must be <area>.<lower-case-slug>' }
        if ($ids[$w]) { Bad $w 'duplicate id' }; $ids[$w] = 1
        Only $w $e 'id','title','desc','level','risk','security','undo','undoNote','breaks','builds','editions','restart','actions','evidence'
        Text2 $w $e 'title' $true; Text2 $w $e 'desc' $true
        if ($e.level -cnotin 'safe','balanced','strong','extreme','optional') { Bad $w "level '$($e.level)'" }
        if ($e.risk -cnotin 'low','medium','high') { Bad $w "risk '$($e.risk)'" }
        if ($e.undo -cnotin 'full','partial','none') { Bad $w "undo '$($e.undo)'" }
        if ($e.restart -cnotin 'none','explorer','signout','reboot') { Bad $w "restart '$($e.restart)'" }
        if ($e.security -isnot [bool]) { Bad $w 'security must be true or false' }
        if ($e.security -and $e.level -ne 'optional') { Bad $w 'security entries must be level optional' }
        if ($e.undo -eq 'none' -and $e.level -in 'safe','balanced') { Bad $w 'undo none is not allowed in safe or balanced' }
        if ($e.level -eq 'safe' -and ($e.risk -ne 'low' -or $e.undo -ne 'full')) { Bad $w 'safe needs low risk and full undo' }
        Text2 $w $e 'undoNote' ($e.undo -ne 'full'); Text2 $w $e 'breaks' ($e.risk -ne 'low')
        Builds $w $e
        if (-not (Has $e 'evidence')) { Bad $w 'missing evidence' } else {
            Only "$w evidence" $e.evidence 'kind','note','refs'
            if ($e.evidence.kind -cnotin 'docs','observed','direct') { Bad $w "evidence.kind '$($e.evidence.kind)'" }
            if (-not $e.evidence.note) { Bad $w 'evidence.note is empty' }
            if (-not @($e.evidence.refs).Count -and $e.evidence.kind -ne 'direct' -and -not ($e.evidence.kind -eq 'observed' -and $e.evidence.note -match '\b26\d{3}\b')) { Bad $w 'evidence.refs is empty: link it, or say on which build we saw it' }
            foreach ($r in $e.evidence.refs) { if ($r -notmatch '^https?://\S+$') { Bad $w "ref '$r'" } }
        }
        if (-not @($e.actions).Count) { Bad $w 'no actions' }
        foreach ($a in $e.actions) {
            Builds $w $a
            $t = switch ($a.type) {
                'registry' {
                    Only $w $a 'type','path','name','kind','value','op','needsKey','builds'
                    if ($a.path -notmatch '^HK(LM|CU)\\[^\\].*[^\\]$' -or $a.path -match '\\\\|/') { Bad $w "path '$($a.path)'" }
                    if ($a.path -match '^HKLM\\SYSTEM\\CurrentControlSet\\Services\\[^\\]+$' -and $a.name -eq 'Start') { Bad $w 'use a service action for Start' }
                    if (Has $a 'op') { if ($a.op -cnotin 'delete','deleteKey') { Bad $w "op '$($a.op)'" }; if (Has $a 'value') { Bad $w 'op and value together' } }
                    else {
                        if ($a.kind -cnotin 'DWord','QWord','String','ExpandString','MultiString','Binary') { Bad $w "kind '$($a.kind)' for $($a.name)" }
                        elseif (-not (Has $a 'value')) { Bad $w "no value for $($a.name)" }
                        elseif ($a.kind -eq 'DWord' -and ($a.value -is [string] -or $a.value -lt 0 -or $a.value -gt 4294967295)) { Bad $w "DWord value '$($a.value)' for $($a.name) must be a number from 0 to 4294967295" }
                        elseif ($a.kind -in 'String','ExpandString' -and $a.value -isnot [string]) { Bad $w "$($a.name) needs a text value" }
                        elseif ($a.kind -in 'Binary','MultiString' -and $a.value -isnot [array]) { Bad $w "$($a.name) needs a list" }
                    }
                    if ($a.op -ne 'deleteKey' -and -not (Has $a 'name')) { Bad $w 'registry action without name' }
                    if ($a.op -eq 'deleteKey') { "reg|$($a.path)" } else { "reg|$($a.path)|$($a.name)" }
                }
                'service' {
                    Only $w $a 'type','name','startup','builds'
                    if ($a.startup -cnotin 'Disabled','Manual','Automatic','AutomaticDelayed') { Bad $w "startup '$($a.startup)'" }
                    if ($a.name -in $vital) { Bad $w "service $($a.name) must not be touched: Windows needs it" }
                    if ($a.name -match '[*?_]') { Bad $w "service name '$($a.name)': no wildcards or per-user suffix" }
                    "service|$($a.name)"
                }
                'task' {
                    Only $w $a 'type','path','name','builds'
                    if ($a.path -notmatch '^\\(.*\\)?$') { Bad $w "task path '$($a.path)'" }
                    if (-not $a.name -or $a.name -eq '*' -and $a.path -eq '\') { Bad $w 'task name' }
                    "task|$($a.path)$($a.name)"
                }
                'appx' {
                    Only $w $a 'type','name','storeId','system','builds'
                    if ($a.name -notmatch '^[\w.\-*]{4,}$' -or $a.name -match '^\*|^Microsoft\.?\*$|^MicrosoftWindows\.?\*$') { Bad $w "appx name '$($a.name)' is too broad or malformed" }
                    if ((Has $a 'storeId') -and $a.storeId -notmatch '^[A-Z0-9]{12}$|^XP[A-Z0-9]{12}$') { Bad $w "storeId '$($a.storeId)'" }
                    "appx|$($a.name)"
                }
                'capability' { Only $w $a 'type','name','builds'; if (-not $a.name -or $a.name -match '~|\*') { Bad $w "capability '$($a.name)'" }; "capability|$($a.name)" }
                'feature' { Only $w $a 'type','name','state','builds'; if ($a.state -cnotin 'enabled','disabled') { Bad $w "feature state '$($a.state)'" }; "feature|$($a.name)" }
                'procedure' {
                    Only $w $a 'type','name','args','builds'
                    if ($procs.Count -and -not $procs[[string]$a.name]) { Bad $w "procedure '$($a.name)' does not exist in engine/procedures.ps1" }
                    "procedure|$($a.name)|$($a.args | ConvertTo-Json -Compress)"
                }
                default { Bad $w "action type '$($a.type)'"; $null }
            }
            if ($t) { $k = $t.ToLower(); if ($targets[$k]) { Bad $w "$t is already in $($targets[$k])" } else { $targets[$k] = $w } }
        }
    }
    foreach ($r in $doc.rejected) {
        $rejected++; Only "$($f.Name) rejected" $r 'targets','why','reason','refs'
        if ($r.why -cnotin 'placebo','obsolete','harmful','out-of-scope','not-a-change') { Bad $f.Name "rejected.why '$($r.why)'" }
        if (-not $r.reason) { Bad $f.Name "rejected without reason: $($r.targets -join ', ')" }
        foreach ($t in $r.targets) { if ($t -notmatch '^(reg|service|task|appx|capability|feature|other)\|.') { Bad $f.Name "rejected target '$t'" } }
    }
}
# The guided page: every pattern still names something that the page may show
$plain = @(Get-ChildItem "$PSScriptRoot\..\catalog\*.json" | ForEach-Object { (Get-Content $_ -Raw -Encoding utf8 | ConvertFrom-Json).entries } | Where-Object { -not $_.security } | ForEach-Object { $_.id })
foreach ($t in (Get-Content "$PSScriptRoot\..\ui\guide.json" -Raw -Encoding utf8 | ConvertFrom-Json).groups.topics) {
    foreach ($l in 'en', 'es') { if (-not $t.title.$l -or -not $t.desc.$l) { Bad 'guide.json' "$($t.id) has no title or description in '$l'" } }
    foreach ($p in $t.entries) { if (-not @($plain -like $p).Count) { Bad 'guide.json' "$($t.id): nothing is called '$p', or it lowers security" } }
}
$show = if ($Area) { $errors | Where-Object { $e = $_; $Area | Where-Object { $e -match "^'?$_[. ]" } } } else { $errors }
$show
"$count entries, $($targets.Count) actions, $rejected rejected groups, $(@($show).Count) problems"
if (@($show).Count) { exit 1 }
