[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
# Hosted Windows compiled Setup reflection + one same-user disposable pipe.
# No elevated Process.Start, UAC, sensors, installed product, or persistent fixture.
if($PSVersionTable.PSEdition -cne 'Desktop' -or
   $env:GITHUB_ACTIONS -cne 'true' -or
   $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or
   $env:RUNNER_OS -cne 'Windows' -or
   $env:GITHUB_REPOSITORY -cne 'GOD13emad/TaskbarMonitorEnhanced' -or
   $env:GITHUB_SHA -cnotmatch '^[a-f0-9]{40}$') {
    throw 'TBME_EMBEDDED_HELPER_HOSTED_WINDOWS_ONLY'
}
$repo=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$setup=Join-Path $repo 'build\_out\Setup\TaskbarMonitorEnhanced_Setup_1.7.10.exe'
if(-not [IO.File]::Exists($setup)){throw 'TBME_SENSOR_IPC_COMPILED_SETUP_MISSING'}
$assembly=[Reflection.Assembly]::LoadFile([IO.Path]::GetFullPath($setup))
$type=$assembly.GetType('SetupProgram',$true)
$flags=[Reflection.BindingFlags]'Static,NonPublic'
$builder=$type.GetMethod('BuildElevatedSensorProcessInfo',$flags,$null,
  [Type[]]@([string],[string],[string],[string]),$null)
$resource=$type.GetMethod('Resource',$flags,$null,[Type[]]@([string]),$null)
$nested=$type.GetNestedType('SensorRequestServer',[Reflection.BindingFlags]'NonPublic')
if(-not $builder -or -not $resource -or -not $nested){
    throw 'TBME_SENSOR_IPC_PRODUCTION_METHOD_MISSING'
}
$frameBuilder=$nested.GetMethod('BuildFrame',[Reflection.BindingFlags]'Static,NonPublic,Public',
  $null,[Type[]]@([string],[string],[string],[string]),$null)
$ctor=$nested.GetConstructor([Reflection.BindingFlags]'Instance,NonPublic,Public',
  $null,[Type[]]@([string],[string],[string],[string]),$null)
if(-not $frameBuilder -or -not $ctor){throw 'TBME_SENSOR_IPC_CONSTRUCTOR_MISSING'}
$stream=[IO.Stream]$resource.Invoke($null,
  [object[]]@([string]'Payload.TBME_Setup_Elevated_Helper.ps1'))
if(-not $stream){throw 'TBME_SENSOR_IPC_IMMUTABLE_PE_RESOURCE_MISSING'}
$reader=$null
try{
    $reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true)
    $original=$reader.ReadToEnd()
}finally{
    if($reader){$reader.Dispose()}else{$stream.Dispose()}
}
$checks=0
$pipeName='tbme_sensor_request_'+('a'*32)
$nonce='b'*32
$statusPipe='tbme_sensor_'+('c'*32)
$statusNonce='d'*32
$psi=[Diagnostics.ProcessStartInfo]$builder.Invoke($null,
  [object[]]@([string]$pipeName,[string]$nonce,[string]$statusPipe,[string]$statusNonce))
$expected=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
if($psi.FileName -cne $expected -or
   $psi.WorkingDirectory -cne [IO.Path]::GetDirectoryName($expected) -or
   $psi.Verb -cne 'runas' -or -not $psi.UseShellExecute) {
    throw 'TBME_SENSOR_IPC_TRUSTED_UAC_TARGET_MISSING'
}
$checks++
$prefix='-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand '
$commandPrefix='-NoProfile -NonInteractive -WindowStyle Hidden -Command '
if($psi.Arguments.Length -gt 31000 -or $psi.Arguments.Contains('-File ')){
    throw 'TBME_SENSOR_IPC_DYNAMIC_PROCESS_ARGUMENTS'
}
if($psi.Arguments.StartsWith($prefix,[StringComparison]::Ordinal)){
    $code=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($psi.Arguments.Substring($prefix.Length)))
}elseif($psi.Arguments.StartsWith($commandPrefix,[StringComparison]::Ordinal)){
    $wrapped=$psi.Arguments.Substring($commandPrefix.Length)
    if(-not $wrapped.StartsWith('"& { ',[StringComparison]::Ordinal) -or -not $wrapped.EndsWith(' }"',[StringComparison]::Ordinal)){
        throw 'TBME_SENSOR_IPC_FALLBACK_WRAPPER_INVALID'
    }
    $code=$wrapped.Substring(5,$wrapped.Length-8)
}else{throw 'TBME_SENSOR_IPC_TRANSPORT_INVALID'}
$tokens=$null;$parseErrors=$null
[void][Management.Automation.Language.Parser]::ParseInput(
  $code,[ref]$tokens,[ref]$parseErrors)
if($parseErrors -and $parseErrors.Count -gt 0){
    throw ('TBME_SENSOR_IPC_SCRIPT_PARSE_ERROR '+$parseErrors[0])
}
$checks++
if(-not $code.Contains($pipeName) -or -not $code.Contains($nonce) -or
   -not $code.Contains('[IO.Pipes.NamedPipeClientStream]') -or
   -not $code.Contains('HELLO|') -or -not $code.Contains('ACK|') -or
   $code.Contains('C:\untrusted') -or $code.Contains('D:\another')) {
    throw 'TBME_SENSOR_IPC_COMMAND_CONTAINS_CALLER_DATA_OR_LACKS_HANDSHAKE'
}
$checks++
$match=[regex]::Match($code,
  "(?m)^\`$blob=\[Convert\]::FromBase64String\('(?<payload>[A-Za-z0-9+/=]+)'\)$")
if(-not $match.Success){throw 'TBME_SENSOR_IPC_PE_GZIP_MISSING'}
$memory=[IO.MemoryStream]::new(
  [Convert]::FromBase64String($match.Groups['payload'].Value))
$zip=[IO.Compression.GZipStream]::new(
  $memory,[IO.Compression.CompressionMode]::Decompress)
$reader=[IO.StreamReader]::new($zip,[Text.Encoding]::UTF8)
try{$roundtrip=$reader.ReadToEnd()}finally{
  $reader.Dispose();$zip.Dispose();$memory.Dispose()
}
# R335 preserves executable tokens while removing only trusted comment/blank lines
# and outer whitespace. Never accept arbitrary code supplied over request IPC.
$compactor=$type.GetMethod('CompactTrustedHelperSource',$flags,$null,[Type[]]@([string]),$null)
if(-not $compactor){throw 'TBME_TRUSTED_COMPACTOR_MISSING'}
$expectedCompact=[string]$compactor.Invoke($null,[object[]]@($original))
if($roundtrip -cne $expectedCompact){throw 'TBME_SENSOR_IPC_PE_RESOURCE_COMPACTION_MISMATCH'}
$originalTokens=$null;$originalErrors=$null
$compactTokens=$null;$compactErrors=$null
[void][Management.Automation.Language.Parser]::ParseInput($original,[ref]$originalTokens,[ref]$originalErrors)
[void][Management.Automation.Language.Parser]::ParseInput($roundtrip,[ref]$compactTokens,[ref]$compactErrors)
if(@($originalErrors|Where-Object {$_}).Count -or @($compactErrors|Where-Object {$_}).Count){
    throw 'TBME_SENSOR_IPC_TRUSTED_SOURCE_PARSE_FAILURE'
}
$before=@($originalTokens|Where-Object {$_.Kind -notin @('Comment','NewLine','EndOfInput')})
$after=@($compactTokens|Where-Object {$_.Kind -notin @('Comment','NewLine','EndOfInput')})
if($before.Count -ne $after.Count){throw 'TBME_SENSOR_IPC_COMPACTION_TOKEN_COUNT_CHANGED'}
for($i=0;$i -lt $before.Count;$i++){
    if($before[$i].Kind -ne $after[$i].Kind -or $before[$i].Text -cne $after[$i].Text){
        throw ('TBME_SENSOR_IPC_COMPACTION_TOKEN_CHANGED_'+$i)
    }
}
$checks++
$hashMethod=$type.GetMethod('Sha256Resource',$flags,$null,[Type[]]@([string]),$null)
if(-not $hashMethod){throw 'TBME_SENSOR_RESOURCE_HASH_METHOD_MISSING'}
foreach($resourceName in @('Payload.TaskbarMonitorSensorBroker.exe','Payload.TaskbarMonitorSensorSupervisor.exe','Payload.LibreHardwareMonitor.zip')){
    $hash=[string]$hashMethod.Invoke($null,[object[]]@($resourceName))
    if($hash -cnotmatch '^[0-9A-F]{64}$' -or -not $code.Contains($hash)){throw 'TBME_SENSOR_PE_HASH_NOT_IN_BOOTSTRAP'}
}
$pinAt=$roundtrip.IndexOf('$script:PinnedBackendZip=Open-VerifiedSensorResource',[StringComparison]::Ordinal)
$logAt=$roundtrip.IndexOf('if($StatusPipe -cnotmatch',[StringComparison]::Ordinal)
if($pinAt -lt 0 -or $logAt -le $pinAt -or $roundtrip.Contains('Start-Process -FilePath $PawnPayload') -or $roundtrip.Contains('Get-ChildItem -LiteralPath $BackendRoot -File -Recurse')){
    throw 'TBME_SENSOR_PAYLOAD_CUSTODY_REGRESSION'
}
$checks++
foreach($forbidden in @('New-Item -ItemType Directory -Force -Path $LogsRoot','Add-Content -LiteralPath $LogPath','Set-Content -LiteralPath $ResultPath')){
    if($original.Contains($forbidden) -or $roundtrip.Contains($forbidden)){throw 'TBME_ELEVATED_PROFILE_STATUS_WRITE_REINTRODUCED'}
}
if(-not $code.Contains($statusPipe) -or -not $code.Contains($statusNonce)){throw 'TBME_STATUS_CHANNEL_IDENTIFIERS_MISSING'}
$checks++
function CheckFrame([string]$mode,[string]$payload,[string]$root,[string]$user){
    $frame=[string]$frameBuilder.Invoke($null,[object[]]@($mode,$payload,$root,$user))
    $parts=$frame.Split('|')
    if($parts.Length -ne 4 -or $parts[0] -cne $mode -or $frame.Length -gt 30000) {
        throw 'TBME_SENSOR_IPC_FRAME_BOUNDARY_INVALID'
    }
    foreach($pair in @(@(1,$payload),@(2,$root),@(3,$user))) {
        $actual=[Text.Encoding]::UTF8.GetString(
           [Convert]::FromBase64String($parts[[int]$pair[0]]))
        if($actual -cne $pair[1]){throw 'TBME_SENSOR_IPC_DATA_ONLY_ROUNDTRIP_FAIL'}
    }
    if($code.Contains($payload) -or $code.Contains($root) -or $code.Contains($user)) {
        throw 'TBME_SENSOR_IPC_CALLER_DATA_ENTERED_COMMAND'
    }
    $script:checks++
}
CheckFrame 'Install' 'C:\untrusted\payload' 'D:\another\root' "owner' ; not_executed"
CheckFrame 'Uninstall' 'C:\test' 'C:\app' ('A'*3000)
function RejectFrame([string]$mode,[string]$payload,[string]$root,[string]$user){
    $denied=$false
    try{[void]$frameBuilder.Invoke($null,[object[]]@($mode,$payload,$root,$user))}
    catch{
        if($_.Exception.GetBaseException().Message -match 'operation|too long|missing|invalid|limit'){
            $denied=$true
        }else{throw}
    }
    if(-not $denied){throw 'TBME_SENSOR_IPC_FRAME_UNSAFE_ACCEPTED'}
    $script:checks++
}
RejectFrame 'RunArbitraryScript' 'C:\test' 'C:\root' 'owner'
RejectFrame 'Install' 'C:\test' 'C:\root' ('A'*4097)
# Real one-instance SID-ACL pipe constructor on ephemeral hosted worker.
$server=$null;$client=$null
try{
    $server=[IDisposable]$ctor.Invoke(
      [object[]]@([string]'Install',[string]'C:\fixture',[string]'C:\app',[string]'owner'))
    $field=$nested.GetField('Name',
      [Reflection.BindingFlags]'Instance,Public,NonPublic')
    $name=[string]$field.GetValue($server)
    if($name -cnotmatch '^tbme_sensor_request_[0-9a-f]{32}$'){
        throw 'TBME_SENSOR_IPC_RANDOM_ONE_SHOT_NAME_MISSING'
    }
    $client=[IO.Pipes.NamedPipeClientStream]::new('.',$name,
      [IO.Pipes.PipeDirection]::InOut)
    $client.Connect(3000)
    if(-not $client.IsConnected){throw 'TBME_SENSOR_IPC_SID_ACL_CONNECT_FAILED'}
    $checks++
}finally{
    if($client){$client.Dispose()}
    if($server){$server.Dispose()}
}
function RejectCommand([string]$badName,[string]$badNonce){
    $denied=$false
    try{[void]$builder.Invoke($null,[object[]]@($badName,$badNonce,$statusPipe,$statusNonce))}
    catch{
        if($_.Exception.GetBaseException().Message -match 'identifiers|invalid') {
            $denied=$true
        }else{throw}
    }
    if(-not $denied){throw 'TBME_SENSOR_IPC_INVALID_COMMAND_ID_ACCEPTED'}
    $script:checks++
}
RejectCommand 'not-a-private-pipe' $nonce
RejectCommand $pipeName 'unsafe;#'
# R305 forward-port: verify the exact PE Helper admits identity and path before any log write.
$entry='$validatedSensorSid=Assert-SensorPrivilegedBoundary $Mode $PayloadDir $AppRoot $UserId'
$firstWrite='if($StatusPipe -cnotmatch'
$entryAt=$roundtrip.IndexOf($entry,[StringComparison]::Ordinal)
$writeAt=$roundtrip.IndexOf($firstWrite,[StringComparison]::Ordinal)
if($entryAt -lt 0 -or $writeAt -lt 0 -or $entryAt -ge $writeAt){throw 'TBME_IPC_PRIVILEGED_PREWRITE_ORDER_INVALID'}
$checks++
# Real non-elevated OS PowerShell child using the EXACT production
# compiled encoded bootstrap and PE resource; unresolvable fake Windows
# principal must fail before ANY shared task/driver/process mutation.
# All diagnostic outputs and optional hostile marker are constrained to an
# ephemeral Github-hosted worker RUNNER_TEMP fixture.
if([string]::IsNullOrWhiteSpace($env:RUNNER_TEMP) -or
   $env:GITHUB_RUN_ID -cnotmatch '^[0-9]{5,20}$' -or
   $env:GITHUB_RUN_ATTEMPT -cnotmatch '^[0-9]{1,10}$') {
    throw 'TBME_SENSOR_IPC_DISPOSABLE_RUNNER_PROVENANCE_ABSENT'
}
function CheckRealNonElevatedChild([int]$padding,[string]$case='invalid-user') {
    $temp=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')
    $fixture=Join-Path $temp (
       'tbme_ipc_no_uac_'+$env:GITHUB_RUN_ID+'_'+$env:GITHUB_RUN_ATTEMPT+'_'+
       $padding+'_'+[Guid]::NewGuid().ToString('N'))
    if(-not [string]::Equals(
        [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($fixture)),
        $temp,[StringComparison]::OrdinalIgnoreCase) -or
       [IO.Directory]::Exists($fixture) -or [IO.File]::Exists($fixture)) {
        throw 'TBME_SENSOR_IPC_REAL_FIXTURE_NOT_FRESH_OR_TEMP_OWNED'
    }
    $server=$null;$child=$null
    [void][IO.Directory]::CreateDirectory($fixture)
    try {
        $fakeApp=Join-Path $fixture 'not-installed'
        $fakePayload=Join-Path $fixture 'payload'
        $marker=Join-Path $fixture 'INJECTION_MARKER.txt'
        $malicious="NoSuchAccount_"+[Guid]::NewGuid().ToString('N')+
          "'; [IO.File]::WriteAllText('"+$marker+"','BAD'); #"+('X'*$padding)
        $expected='SENSOR_BOUNDARY_USER_ID_UNRESOLVABLE'
        if($case -ceq 'foreign-sid'){
            $malicious='S-1-5-21-111111111-222222222-333333333-1001'
            $expected='SENSOR_BOUNDARY_ELEVATED_TOKEN_ACCOUNT_MISMATCH'
        }elseif($case -ceq 'foreign-root'){
            $malicious=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            $expected='SENSOR_BOUNDARY_APP_ROOT_OUTSIDE_USER_PROFILE'
        }
        $server=[IDisposable]$ctor.Invoke(
          [object[]]@([string]'Uninstall',[string]$fakePayload,[string]$fakeApp,
                      [string]$malicious))
        $fieldName=$nested.GetField('Name',
          [Reflection.BindingFlags]'Instance,Public,NonPublic')
        $fieldNonce=$nested.GetField('Nonce',
          [Reflection.BindingFlags]'Instance,Public,NonPublic')
        $name=[string]$fieldName.GetValue($server)
        $freshNonce=[string]$fieldNonce.GetValue($server)
        $psi=[Diagnostics.ProcessStartInfo]$builder.Invoke(
          $null,[object[]]@($name,$freshNonce,$statusPipe,$statusNonce))
        # Test-specific override is ONLY to prevent actual UAC.
        # Production still uses UseShellExecute=true and Verb=runas.
        $psi.Verb=''
        $psi.UseShellExecute=$false
        $psi.CreateNoWindow=$true
        $psi.RedirectStandardOutput=$true
        $psi.RedirectStandardError=$true
        $child=[Diagnostics.Process]::Start($psi)
        if(-not $child){throw 'TBME_SENSOR_IPC_REAL_CHILD_NOT_STARTED'}
        $deliver=$nested.GetMethod('DeliverTo',
          [Reflection.BindingFlags]'Instance,Public,NonPublic')
        if(-not $deliver){throw 'TBME_SENSOR_IPC_REAL_DELIVERY_METHOD_MISSING'}
        [void]$deliver.Invoke($server,[object[]]@($child,30000))
        if(-not $child.WaitForExit(20000)){
            throw 'TBME_SENSOR_IPC_REAL_CHILD_NOT_TERMINATED'
        }
        $errorText=$child.StandardError.ReadToEnd()
        $outputText=$child.StandardOutput.ReadToEnd()
        # Rejection is now BEFORE even creating the caller's Logs directory.
        if($child.ExitCode -eq 0 -or
           -not $errorText.Contains($expected) -or
           [IO.Directory]::Exists($fakeApp) -or
           [IO.Directory]::Exists($fakePayload) -or [IO.File]::Exists($marker)) {
            throw ('TBME_SENSOR_IPC_REAL_PREWRITE_REFUSAL_FAILED: exit='+
                   $child.ExitCode+' case='+$case+' stderr='+$errorText+' '+$outputText)
        }
        $script:checks++
    }finally {
        if($child){
            try{if(-not $child.HasExited){$child.Kill();$child.WaitForExit(3000)|Out-Null}}catch{}
            $child.Dispose()
        }
        if($server){$server.Dispose()}
        if([IO.Directory]::Exists($fixture)){
            [IO.Directory]::Delete($fixture,$true)
            if([IO.Directory]::Exists($fixture)){
                throw 'TBME_SENSOR_IPC_REAL_FIXTURE_CLEANUP_FAILED'
            }
        }
    }
}
CheckRealNonElevatedChild 0
CheckRealNonElevatedChild 3072
CheckRealNonElevatedChild 0 'foreign-sid'
CheckRealNonElevatedChild 0 'foreign-root'
'TBME_SENSOR_IPC_NO_CALLER_COMMAND_SOURCE_PASS Cases='+$checks+' NO_UAC_OR_OWNER_MUTATION'

# Separate hosted-only positive and negative resource lease tests. We only
# dot-source named helper function definitions from trusted repository text;
# the elevated script's top-level mutation path is NEVER invoked.
$definitions=@(
 'Assert-SensorBoundaryNoReparse',
 'Open-VerifiedSensorResource',
 'Copy-VerifiedSensorResource',
 'Expand-VerifiedSensorBackend'
)
$helper=Join-Path $repo 'installer\TBME_Setup_Elevated_Helper.ps1'
$helperTokens=$null;$helperErrors=$null
$helperAst=[Management.Automation.Language.Parser]::ParseFile($helper,[ref]$helperTokens,[ref]$helperErrors)
if(@($helperErrors).Count){throw 'TBME_RESOURCE_HELPER_FUNCTION_PARSE_FAILED'}
foreach($name in $definitions){
 $found=@($helperAst.FindAll({
  param($node)
  $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
   [string]::Equals($node.Name,$name,[StringComparison]::Ordinal)
 },$true))
 if($found.Count -ne 1){throw ('TBME_TRUSTED_FUNCTION_SOURCE_MISSING_'+$name)}
 . ([ScriptBlock]::Create([string]$found[0].Extent.Text))
}
$bench=Join-Path ([IO.Path]::GetFullPath($env:RUNNER_TEMP)) (
 'tbme-sensor-resource-lease-'+$env:GITHUB_RUN_ID+'-'+$env:GITHUB_RUN_ATTEMPT)
if([IO.Directory]::Exists($bench)){throw 'TBME_RESOURCE_LEASE_FIXTURE_COLLISION'}
[void][IO.Directory]::CreateDirectory($bench)
try{
 $inputPath=Join-Path $bench 'fixture-broker.bin'
 $targetPath=Join-Path $bench 'fixture-broker-copy.bin'
 [IO.File]::WriteAllBytes($inputPath,[Text.Encoding]::UTF8.GetBytes('trusted-source-pinned'))
 $hash=(Get-FileHash -LiteralPath $inputPath -Algorithm SHA256).Hash
 $lease=Open-VerifiedSensorResource $inputPath $hash
 try{
  Copy-VerifiedSensorResource $lease $targetPath
  if((Get-FileHash -LiteralPath $targetPath).Hash -cne $hash){
   throw 'TBME_PINNED_BROKER_STREAM_COPY_MISMATCH'
  }
  $renameDenied=$false
  try{[IO.File]::Move($inputPath,($inputPath+'.moved'))}
  catch [IO.IOException]{$renameDenied=$true}
  catch [UnauthorizedAccessException]{$renameDenied=$true}
  if(-not $renameDenied){throw 'TBME_PINNED_BROKER_RENAME_ALLOWED'}
 }finally{$lease.Dispose()}
 [IO.File]::Move($inputPath,($inputPath+'.moved'))
 $zipPath=Join-Path $bench 'fixture-backend.zip'
 Add-Type -AssemblyName System.IO.Compression
 $disk=[IO.FileStream]::new($zipPath,[IO.FileMode]::Create,
   [IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
 try{
  $archive=[IO.Compression.ZipArchive]::new($disk,[IO.Compression.ZipArchiveMode]::Create,$true)
  try{
   $entry=$archive.CreateEntry('LibreHardwareMonitorLib.dll')
   $content=[Text.Encoding]::UTF8.GetBytes('trusted-lib-bytes')
   $payload=$entry.Open()
   try{$payload.Write($content,0,$content.Length)}finally{$payload.Dispose()}
  }finally{$archive.Dispose()}
 }finally{$disk.Dispose()}
 $trustedZipHash=(Get-FileHash -LiteralPath $zipPath).Hash
 $backend=Open-VerifiedSensorResource $zipPath $trustedZipHash
 $backendDir=Join-Path $bench 'safe-backend'
 [void][IO.Directory]::CreateDirectory($backendDir)
 try{Expand-VerifiedSensorBackend $backend $backendDir}
 finally{$backend.Dispose()}
 if([IO.File]::ReadAllText((Join-Path $backendDir 'LibreHardwareMonitorLib.dll')) -cne 'trusted-lib-bytes'){
  throw 'TBME_PINNED_BACKEND_EXTRACTION_MISMATCH'
 }
 $malicious=Join-Path $bench 'malicious-backend.zip'
 $disk=[IO.FileStream]::new($malicious,[IO.FileMode]::Create,
   [IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
 try{
  $archive=[IO.Compression.ZipArchive]::new($disk,[IO.Compression.ZipArchiveMode]::Create,$true)
  try{
   $entry=$archive.CreateEntry('../escape-marker.bin')
   $payload=$entry.Open()
   try{$payload.WriteByte(42)}finally{$payload.Dispose()}
  }finally{$archive.Dispose()}
 }finally{$disk.Dispose()}
 $evilHash=(Get-FileHash -LiteralPath $malicious).Hash
 $evil=Open-VerifiedSensorResource $malicious $evilHash
 $evilDir=Join-Path $bench 'evil-root'
 [void][IO.Directory]::CreateDirectory($evilDir)
 $refused=$false
 try{
  try{Expand-VerifiedSensorBackend $evil $evilDir}
  catch{
   if($_.Exception.Message -like '*SENSOR_BACKEND_ENTRY_TRAVERSAL_REFUSED*'){$refused=$true}
   else{throw}
  }
 }finally{$evil.Dispose()}
 if(-not $refused -or [IO.File]::Exists((Join-Path $bench 'escape-marker.bin'))){
  throw 'TBME_BACKEND_ARCHIVE_TRAVERSAL_NOT_REFUSED'
 }
}finally{[IO.Directory]::Delete($bench,$true)}
'TBME_PINNED_RESOURCE_RUNTIME_CONTRACT_PASS Cases=3 NO_UAC_OR_OWNER_MUTATION'

# R308/R344 protected rollback custody: live Helper AST functions are executed
# only in a fresh admin-owned disposable GitHub-hosted Windows Temp fixture.
# NEVER modify owner ProgramFiles, active products, tasks, drivers or profiles.
if($original.Contains('Join-Path $PayloadDir ''_sensor_rollback''') -or
   $roundtrip.Contains('Join-Path $PayloadDir ''_sensor_rollback''') -or
   $original.Contains('Remove-Item -LiteralPath $LiveJson,$GpuJson,$StorageJson,$SupervisorState') -or
   $roundtrip.Contains('Remove-Item -LiteralPath $LiveJson,$GpuJson,$StorageJson,$SupervisorState')){
 throw 'TBME_ELEVATED_USER_TEMP_OR_PROFILE_DELETE_REINTRODUCED'
}
foreach($required in @(
    'Join-Path ([IO.Path]::GetDirectoryName($BrokerRoot)) ''.tbme-sensor-rollback''',
    'SENSOR_ROLLBACK_EXISTING_PROTECTED_JOURNAL_REFUSED',
    'SENSOR_JOURNAL_UNTRUSTED_WRITE_ACE',
    'SENSOR_ROLLBACK_PROTECTED_SNAPSHOT_CHANGED',
    'Assert-ProtectedSensorRollback',
    'SENSOR_ROLLBACK_RESTORED_TREE_SHA_MISMATCH',
    '$stateTs -ge $script:SensorStartedUtc',
    '$ts -ge $script:SensorStartedUtc'
)){
 if(-not $original.Contains($required) -or -not $roundtrip.Contains($required)){
  throw ('TBME_PROTECTED_ROLLBACK_SOURCE_OR_PE_MISSING_'+$required)
 }
}
$helperTokens=$null;$helperErrors=$null
$helperAst=[Management.Automation.Language.Parser]::ParseFile(
 $helper,[ref]$helperTokens,[ref]$helperErrors)
if(@($helperErrors).Count){throw 'TBME_PROTECTED_JOURNAL_PARSER_FAILURE'}
foreach($name in @('Assert-SensorBoundaryNoReparse','Assert-SensorJournalTrustedAcl',
                   'Get-ProtectedSensorTreeInventory','New-ProtectedSensorRollback',
                   'Assert-ProtectedSensorRollback','Clear-ProtectedSensorRollback')){
 $nodes=@($helperAst.FindAll({param($n)
   $n -is [Management.Automation.Language.FunctionDefinitionAst] -and
   [string]::Equals($n.Name,$name,[StringComparison]::Ordinal)},$true))
 if($nodes.Count -ne 1){throw ('TBME_PROTECTED_JOURNAL_FUNCTION_NOT_UNIQUE_'+$name)}
 . ([ScriptBlock]::Create([string]$nodes[0].Extent.Text))
}
$testParent=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')
$fixture=Join-Path $testParent ('tbme_r308_acl_'+$env:GITHUB_RUN_ID+'_'+$env:GITHUB_RUN_ATTEMPT)
if([IO.Directory]::Exists($fixture) -or
   -not [string]::Equals([IO.Path]::GetDirectoryName($fixture),$testParent,
                         [StringComparison]::OrdinalIgnoreCase)){
 throw 'TBME_PROTECTED_JOURNAL_TEST_OWNERSHIP_INVALID'
}
$admins=[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$system=[Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$users=[Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
$acl=[Security.AccessControl.DirectorySecurity]::new()
$acl.SetOwner($admins)
$acl.SetAccessRuleProtection($true,$false)
foreach($principal in @($admins,$system)){
 [void]$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
  $principal,[Security.AccessControl.FileSystemRights]::FullControl,
  [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',
  [Security.AccessControl.PropagationFlags]::None,
  [Security.AccessControl.AccessControlType]::Allow))
}
$created=$false
try{
 [void][IO.Directory]::CreateDirectory($fixture,$acl);$created=$true
 $journal=Join-Path $fixture 'protected'
 [void][IO.Directory]::CreateDirectory($journal,$acl)
 Assert-SensorJournalTrustedAcl $journal $true
 $baseInventory=Get-ProtectedSensorTreeInventory $journal $true
 if($baseInventory -cne 'EMPTY_PROTECTED_SNAPSHOT'){
  throw 'TBME_PROTECTED_JOURNAL_EMPTY_ROOT_NOT_IDENTIFIED'
 }
 $leaf=Join-Path $journal 'known-fixture.dat'
 [IO.File]::WriteAllText($leaf,'R308_TEST_NO_OWNER_MUTATION')
 $saved=Get-ProtectedSensorTreeInventory $journal $true
 [IO.File]::WriteAllText($leaf,'R308_TEST_MUTATED_BYTES')
 $changed=Get-ProtectedSensorTreeInventory $journal $true
 if($saved -ceq $changed -or -not $saved.Contains('known-fixture.dat')){
  throw 'TBME_ROLLBACK_PROTECTED_HASH_TAMPER_NOT_DETECTED'
 }
 # ReadAndExecute on an ACL is NOT a Write ACE (prior R344 bug).
 $aclBefore=[IO.Directory]::GetAccessControl($journal)
 [void]$aclBefore.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
  $users,[Security.AccessControl.FileSystemRights]::ReadAndExecute,
  [Security.AccessControl.InheritanceFlags]::None,
  [Security.AccessControl.PropagationFlags]::None,
  [Security.AccessControl.AccessControlType]::Allow))
 [IO.Directory]::SetAccessControl($journal,$aclBefore)
 Assert-SensorJournalTrustedAcl $journal $true
 $aclBefore.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
  $users,[Security.AccessControl.FileSystemRights]::Write,
  [Security.AccessControl.InheritanceFlags]::None,
  [Security.AccessControl.PropagationFlags]::None,
  [Security.AccessControl.AccessControlType]::Allow))
 [IO.Directory]::SetAccessControl($journal,$aclBefore)
 $denied=$false
 try{Assert-SensorJournalTrustedAcl $journal $true}
 catch{
  if($_.Exception.Message -eq 'SENSOR_JOURNAL_UNTRUSTED_WRITE_ACE'){$denied=$true}
  else{throw}
 }
 if(-not $denied){throw 'TBME_UNTRUSTED_WRITER_ACE_ACCEPTED'}
 'TBME_PROTECTED_ROLLBACK_ACL_SHA_AND_UNTRUSTED_WRITER_NEGATIVES_PASS Cases=4'
}finally{
 if($created){
  # Cleanup only this unique, direct-child, test-owned fixture; no other root.
  [IO.Directory]::Delete($fixture,$true)
  if([IO.Directory]::Exists($fixture)){throw 'TBME_ROLLBACK_FIXTURE_CLEANUP_FAILED'}
 }
}

# R090: compiled result schema and no-write rejection from organization source.
$temp=[IO.Path]::GetFullPath($env:RUNNER_TEMP)
$dll=$setup
$owned=Join-Path $temp ('tbme_r090_schema_owned_'+[guid]::NewGuid().ToString('N'))
if(Test-Path -LiteralPath $owned -PathType Container){throw 'R090_TEST_OWNER_COLLISION'}
if(-not [string]::Equals([IO.Path]::GetDirectoryName($owned),
 $temp.TrimEnd([IO.Path]::DirectorySeparatorChar),[StringComparison]::OrdinalIgnoreCase)){
    throw 'R090_NOT_DIRECT_TEST_TEMP_CHILD'
}
[void][IO.Directory]::CreateDirectory($owned)
$asm=[Reflection.Assembly]::LoadFile($dll)
$type=$asm.GetType('SetupProgram+SensorStatusReceiver',$true)
$validator=$type.GetMethod('ValidateSensorStatusJson',[Reflection.BindingFlags]'NonPublic,Static')
$persist=$type.GetMethod('PersistToUserRoot',[Reflection.BindingFlags]'NonPublic,Instance')
$nonce=$type.GetProperty('Nonce',[Reflection.BindingFlags]'Public,Instance')
$messageField=$type.GetField('message',[Reflection.BindingFlags]'NonPublic,Instance')
if(-not $validator -or -not $persist -or -not $nonce -or -not $messageField){
    throw 'R090_CURRENT_COMPILED_SCHEMA_INTERFACE_MISSING'
}
$base=[ordered]@{
    Status='DEGRADED'
    Message='R090_HARMLESS_DIAGNOSTIC'
    PawnIOStatus='NOT_STARTED'
    PawnIOExitCode=$null
    RebootRequired=$false
    TaskInstalled=$false
    SensorHealthy=$false
    SupervisorHealthy=$false
    CpuTransportHealthy=$false
    GpuTransportHealthy=$false
    StorageTransportHealthy=$false
    CpuDataAvailable=$false
    Architecture='R090_TEST_ONLY'
    RollbackPerformed=$false
    RollbackSucceeded=$false
    PreviousSensorLayerPresent=$false
    Time=(Get-Date).ToString('o')
    LogPath='R090_NON_IO_REFERENCE'
}
if($base.Count -ne 18){throw 'R090_EXPECTED_HELPER_FIELD_COUNT_CHANGED'}
$positive=0;$negative=0;$index=0
function To-Json($fields){
    return [string]($fields|ConvertTo-Json -Compress -Depth 5)
}
function Assert-Case([string]$label,[string]$json,[bool]$shouldPass){
    $script:index++
    $dest=Join-Path $owned ('case_'+$script:index)
    if(Test-Path -LiteralPath $dest){throw 'R090_CASE_PATH_EXISTS'}
    $receiver=[Activator]::CreateInstance($type,$true)
    try{
        $id=[string]$nonce.GetValue($receiver,$null)
        $encoded=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
        $logs=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('R090_BENIGN'))
        $messageField.SetValue($receiver,('TBME80|'+$id+'|'+$encoded+'|'+$logs))
        $succeeded=$false
        try{
            [void]$persist.Invoke($receiver,([object[]]@([string]$dest)))
            $succeeded=$true
        }catch{
            $err=$_.Exception
            while($err.InnerException){$err=$err.InnerException}
            if($shouldPass -or $err -isnot [IO.InvalidDataException]){
                throw ('R090_UNEXPECTED_PARSE_REJECTION_'+$label+': '+$err.GetType().Name+' '+$err.Message)
            }
        }
        if($shouldPass -ne $succeeded){
            throw ('R090_SCHEMA_EXPECTATION_MISMATCH_'+$label+': accepted='+$succeeded)
        }
        if($succeeded){
            $file=Join-Path $dest 'Logs/sensor_install_result.json'
            $log=Join-Path $dest 'Logs/sensor_install.log'
            if(!(Test-Path -LiteralPath $file -PathType Leaf) -or
               !(Test-Path -LiteralPath $log -PathType Leaf) -or
               ([IO.File]::ReadAllText($file) -cnotlike '*Status*')){
                throw ('R090_POSITIVE_STATUS_FILE_NOT_PRODUCED_'+$label)
            }
            $script:positive++
        }else{
            if(Test-Path -LiteralPath $dest){
                throw ('R090_REJECTED_JSON_CREATED_FILES_'+$label)
            }
            $script:negative++
        }
        'R090_'+$label+'_'+$(if($succeeded){'ACCEPTED'}else{'REJECTED'})+'=PASS'
    }finally{
        $receiver.Dispose()
        if(Test-Path -LiteralPath $dest){[IO.Directory]::Delete($dest,$true)}
    }
}
$success=$false
try {
    $normal=To-Json $base
    Assert-Case 'LEGITIMATE_DEGRADED_FULL_SCHEMA' $normal $true
    $ready=[ordered]@{};foreach($k in $base.Keys){$ready[$k]=$base[$k]}
    $ready['Status']='READY';$ready['SensorHealthy']=$true
    $ready['SupervisorHealthy']=$true;$ready['TaskInstalled']=$true
    Assert-Case 'LEGITIMATE_READY_FULL_SCHEMA' (To-Json $ready) $true
    $reboot=[ordered]@{};foreach($k in $base.Keys){$reboot[$k]=$base[$k]}
    $reboot['Status']='REBOOT_REQUIRED';$reboot['RebootRequired']=$true
    Assert-Case 'LEGITIMATE_REBOOT_REQUIRED' (To-Json $reboot) $true
    $afterRollback=[ordered]@{};foreach($k in $base.Keys){$afterRollback[$k]=$base[$k]}
    $afterRollback['Status']='DEGRADED_ROLLED_BACK'
    $afterRollback['RollbackPerformed']=$true
    $afterRollback['RollbackSucceeded']=$true
    Assert-Case 'LEGITIMATE_ROLLBACK' (To-Json $afterRollback) $true
    # R350: the live PE Helper's two interrupted-journal recovery results
    # must be persistable only as non-healthy, typed IPC terminal states.
    foreach($status in @('DEGRADED_PREVIOUS_LAYER_RESTORED',
                          'DEGRADED_ROLLBACK_RECOVERY_REQUIRED')){
        $recovery=[ordered]@{}
        foreach($key in $base.Keys){$recovery[$key]=$base[$key]}
        $recovery['Status']=$status
        Assert-Case ('LEGITIMATE_'+$status) (To-Json $recovery) $true
    }
    foreach($key in $base.Keys){
        $missing=[ordered]@{}
        foreach($k in $base.Keys){if($k -cne $key){$missing[$k]=$base[$k]}}
        Assert-Case ('MISSING_'+$key) (To-Json $missing) $false
    }
    $badReady=[ordered]@{};foreach($k in $base.Keys){$badReady[$k]=$base[$k]}
    $badReady['Status']='READY'
    Assert-Case 'READY_WITH_FALSE_HEALTH' (To-Json $badReady) $false
    foreach($status in @('DEGRADED_PREVIOUS_LAYER_RESTORED',
                          'DEGRADED_ROLLBACK_RECOVERY_REQUIRED')){
        $contradictory=[ordered]@{}
        foreach($key in $base.Keys){$contradictory[$key]=$base[$key]}
        $contradictory['Status']=$status
        $contradictory['SensorHealthy']=$true
        Assert-Case ('RECOVERY_MUST_NOT_REPORT_HEALTHY_'+$status) (To-Json $contradictory) $false
        $contradictory['SensorHealthy']=$false
        $contradictory['TaskInstalled']=$true
        Assert-Case ('RECOVERY_MUST_NOT_REPORT_TASK_INSTALLED_'+$status) (To-Json $contradictory) $false
    }
    $rebootBad=[ordered]@{};foreach($k in $base.Keys){$rebootBad[$k]=$base[$k]}
    $rebootBad['Status']='REBOOT_REQUIRED'
    Assert-Case 'REBOOT_WITHOUT_REBOOT_FLAG' (To-Json $rebootBad) $false
    $malformed=$normal.Substring(0,$normal.Length-1)
    Assert-Case 'TRUNCATED_JSON' $malformed $false
    Assert-Case 'DUPLICATE_STATUS' ($normal.Replace('"Status":','"Status":"READY","Status":')) $false
    Assert-Case 'TRAILING_GARBAGE' ($normal+';evil') $false
    Assert-Case 'INVALID_ESCAPE' ($normal.Replace('R090_HARMLESS_DIAGNOSTIC','\zbad')) $false
    Assert-Case 'UNKNOWN_STATUS' ($normal.Replace('"DEGRADED"','"DOES_NOT_EXIST"')) $false
    Assert-Case 'EMPTY_REQUIRED_MESSAGE' ($normal.Replace('R090_HARMLESS_DIAGNOSTIC','')) $false
    Assert-Case 'STRING_INSTEAD_OF_BOOLEAN' ($normal.Replace('"SensorHealthy":false','"SensorHealthy":"false"')) $false
    Assert-Case 'FRACTIONAL_INT' ($normal.Replace('"PawnIOExitCode":null','"PawnIOExitCode":1.5')) $false
    Assert-Case 'NONNUMERIC_EXIT' ($normal.Replace('"PawnIOExitCode":null','"PawnIOExitCode":"bad"')) $false
    Assert-Case 'EXTRA_FIELD' ($normal.Replace('"Status":','"Unknown":"x","Status":')) $false
    Assert-Case 'NESTED_OBJECT' ($normal.Replace('"Message":"R090_HARMLESS_DIAGNOSTIC"','"Message":{}')) $false
    Assert-Case 'EMPTY_ROOT_OBJECT' '{}' $false
    Assert-Case 'INVALID_ROOT_ARRAY' '[]' $false
    $wrongRoll=[ordered]@{};foreach($k in $base.Keys){$wrongRoll[$k]=$base[$k]}
    $wrongRoll['Status']='DEGRADED_ROLLED_BACK'
    Assert-Case 'ROLLBACK_SUCCESS_WITHOUT_ROLLBACK' (To-Json $wrongRoll) $false
    if($positive -ne 6 -or $negative -ne (18+20)){
        throw ('R090_TEST_COVERAGE_CHANGED_POS_'+$positive+'_NEG_'+$negative)
    }
    'R090_VALID_FULL_SCHEMA_CASES='+$positive
    'R090_INVALID_SCHEMA_CASES='+$negative
    'R090_NO_WRITES_FOR_ALL_REJECTED_CASES=PASS'
    'R090_EXACT_SOURCE_NET48_AND_POWERSHELL51=PASS'
    'R090_PRIVILEGED_HELPER_OR_INSTALLED_HOST_TOUCHED=FALSE'
    $success=$true
}finally{
    if($success){
        [IO.Directory]::Delete($owned,$true)
        if(Test-Path -LiteralPath $owned){throw 'R090_OWNED_TEMP_CLEANUP_FAILED'}
    }else{
        Write-Warning ('R090 failing owned fixture retained at '+$owned)
    }
}

# R080 native actual status receiver, PID/nonce/SID and isolated persistence.
$root=$repo
$dll=$setup
$helper=Join-Path $root 'installer/TBME_Setup_Elevated_Helper.ps1'
if(-not [IO.File]::Exists($dll)){throw 'TEST_DLL_MISSING'}
$asm=[Reflection.Assembly]::LoadFile($dll)
$receiverType=$asm.GetType('SetupProgram+SensorStatusReceiver',$true)
$flags=[Reflection.BindingFlags]'Public,Instance'
$receiverName=$receiverType.GetField('Name',$flags)
$receiverNonce=$receiverType.GetProperty('Nonce',$flags)
$receiverPoll=$receiverType.GetMethod('Poll',$flags)
$receiverHasResult=$receiverType.GetProperty('HasResult',$flags)
$messageField=$receiverType.GetField('message',[Reflection.BindingFlags]'NonPublic,Instance')
if(!$receiverName -or !$receiverNonce -or !$receiverPoll -or !$receiverHasResult -or !$messageField){throw 'ACTUAL_RECEIVER_METHODS_MISSING'}
# Verify that the actual PE resource and checkout source compact identically.
$t=$asm.GetType('SetupProgram',$true)
$compact=$t.GetMethod('CompactTrustedHelperSource',[Reflection.BindingFlags]'NonPublic,Static')
if(!$compact){throw 'R080_COMPACTOR_MISSING'}
$stream=$asm.GetManifestResourceStream('Payload.TBME_Setup_Elevated_Helper.ps1')
if(!$stream){throw 'R080_EMBEDDED_HELPER_MISSING'}
try{
 $reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true)
 $embedded=$reader.ReadToEnd()
}finally{$stream.Dispose()}
$packaged=[string]$compact.Invoke($null,([object[]]@([string]$embedded)))
$fromSource=[string]$compact.Invoke($null,([object[]]@([IO.File]::ReadAllText($helper))))
if($packaged -cne $fromSource){throw 'R080_EMBEDDED_AND_SOURCE_HELPER_DO_NOT_MATCH'}
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($packaged,[ref]$tokens,[ref]$errors)
if(@($errors).Count){throw 'REAL_EMBEDDED_COMPACTED_HELPER_PARSE_INVALID'}
$functions=@($ast.FindAll({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst]},$true))
$need=@('Write-Log','Write-Result')
$bodyFunctions=''
foreach($n in $need){
 $f=@($functions|Where-Object{$_.Name -ceq $n})
 if($f.Count -ne 1){throw ('HELPER_REAL_FUNCTION_MISSING_'+$n)}
 $bodyFunctions+=[string]$f[0].Extent.Text+[char]10
}
$raw=$packaged
$start=$raw.IndexOf('if($StatusPipe -cnotmatch',[StringComparison]::Ordinal)
$end=$raw.IndexOf('$TaskName=',[StringComparison]::Ordinal)
if($start -lt 0 -or $end -le $start -or $raw.IndexOf('if($StatusPipe -cnotmatch',$start+1,[StringComparison]::Ordinal) -ge 0){throw 'HELPER_HANDSHAKE_NOT_UNIQUE'}
$handshake=$raw.Substring($start,$end-$start)
$winps=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
function Verify-One([string]$kind) {
 $receiver=[Activator]::CreateInstance($receiverType,$true)
 $client=$null
 try{
  $name=[string]$receiverName.GetValue($receiver)
  $nonce=[string]$receiverNonce.GetValue($receiver,$null)
  $sentNonce=if($kind -eq 'wrong_nonce'){'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee'}else{$nonce}
  $code='$ErrorActionPreference="Stop"'+[char]10+
    '$StatusPipe="'+$name+'";$StatusNonce="'+$sentNonce+'";'+[char]10+
    $handshake+[char]10+
    '$SupervisorHealthy=$false;$CpuTransportHealthy=$false;$GpuTransportHealthy=$false;'+
    '$StorageTransportHealthy=$false;$CpuDataAvailable=$false;'+
    '$RollbackPerformed=$false;$RollbackSucceeded=$false;$PreviousSensorLayerPresent=$false;'+
    '$ActiveArchitecture="R080_TEST_ONLY";$LogPath="R080_TEST_NO_DISK_PATH";'+[char]10+
    $bodyFunctions+[char]10+
    'Write-Log "R080_TEST_ONLY";'+[char]10+
    'Write-Result "DEGRADED" "R080_HARMLESS_NONADMIN" "SKIPPED" $null $false $false $false;'+[char]10+
    '[Threading.Thread]::Sleep(1000)'+[char]10
  $cmd=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
  $psi=[Diagnostics.ProcessStartInfo]::new()
  $psi.FileName=$winps
  $psi.Arguments='-NoProfile -NonInteractive -EncodedCommand '+$cmd
  $psi.UseShellExecute=$false
  $psi.CreateNoWindow=$true
  $psi.RedirectStandardError=$true
  $client=[Diagnostics.Process]::Start($psi)
  if(!$client){throw 'CLIENT_NOT_STARTED'}
  $success=$false;$rejected=$false;$deadline=[DateTime]::UtcNow.AddSeconds(12)
  while([DateTime]::UtcNow -lt $deadline){
   $expected=if($kind -eq 'wrong_expected_pid'){[Diagnostics.Process]::GetCurrentProcess()}else{$client}
   try{[void]$receiverPoll.Invoke($receiver,([object[]]@($expected)))}
   catch{
    $e=$_.Exception
    while($e.InnerException){$e=$e.InnerException}
     if($kind -eq 'wrong_nonce' -and $e -is [IO.InvalidDataException] -and $e.Message.Contains('HELLO nonce')){$rejected=$true;break}
     if($kind -eq 'wrong_expected_pid' -and $e -is [IO.InvalidDataException] -and $e.Message.Contains('identity mismatch')){$rejected=$true;break}
    throw ('R080_RECEIVER_ERROR_'+$kind+': '+$e.GetType().Name+' '+$e.Message)
   }
   if([bool]$receiverHasResult.GetValue($receiver,$null)){$success=$true;break}
   Start-Sleep -Milliseconds 40
  }
   if($kind -eq 'wrong_nonce' -or $kind -eq 'wrong_expected_pid'){
    if(!$rejected){throw ('R080_EXPECTED_NEGATIVE_REJECTION_'+$kind)}
    'R080_ACTUAL_RECEIVER_'+$kind.ToUpperInvariant()+'=REJECTED'
   }else{
   if(!$success){throw ('R080_REAL_HELPER_FUNCTION_RESULT_NOT_RECEIVED;clientExited='+$client.HasExited)}
   $frame=[string]$messageField.GetValue($receiver)
   $parts=$frame.Split('|')
   if($parts.Length -ne 4 -or $parts[0] -ne 'TBME80' -or $parts[1] -cne $nonce){throw 'R080_FRAME_BOUNDARY_INVALID'}
   $json=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($parts[2]))|ConvertFrom-Json
   $logs=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($parts[3]))
   if($json.Status -cne 'DEGRADED' -or $json.Message -cne 'R080_HARMLESS_NONADMIN' -or !$logs.Contains('R080_TEST_ONLY')){throw 'R080_STATUS_CONTENT_NOT_PRESERVED'}
   'R080_REAL_HELPER_FUNCTION_STATUS_FRAME=PASS'
   'R080_POLL_WITH_OS_PID_NONCE_SESSION=PASS'
   'R080_NO_PRIVILEGED_PERUSER_WRITES=TRUE'
    # Never create/delete the installed AppRoot, even on the hosted runner:
    # Build and Verification may have populated it earlier in this same job.
    # Exercise the *actual* refactored persistence method in a fresh, explicitly
    # test-owned RUNNER_TEMP/OS-TEMP direct child, including schema verification.
    $testBase=$env:RUNNER_TEMP
    if([string]::IsNullOrWhiteSpace($testBase) -or
       -not [IO.Path]::IsPathRooted($testBase)){
      throw 'R080_DISPOSABLE_TEST_ROOT_UNAVAILABLE'
    }
    $baseCanonical=[IO.Path]::GetFullPath($testBase).TrimEnd([IO.Path]::DirectorySeparatorChar)
    $fixture=Join-Path $baseCanonical ('tbme_r080_owned_'+[guid]::NewGuid().ToString('N'))
    if((Test-Path -LiteralPath $fixture) -or
       -not [string]::Equals([IO.Path]::GetDirectoryName($fixture),
                          $baseCanonical,[StringComparison]::OrdinalIgnoreCase)){
      throw 'R080_FIXTURE_NOT_NEW_DIRECT_TEMP_CHILD'
    }
    $normalApp=[string]$t.GetProperty('AppRoot',[Reflection.BindingFlags]'NonPublic,Static').GetValue($null,$null)
    if([string]::Equals($fixture,$normalApp,[StringComparison]::OrdinalIgnoreCase) -or
       $fixture.StartsWith($normalApp+[IO.Path]::DirectorySeparatorChar,
                            [StringComparison]::OrdinalIgnoreCase)){
      throw 'R080_TEST_WOULD_TOUCH_REAL_INSTALLED_APP_ROOT'
    }
    try{
      $persist=$receiverType.GetMethod('PersistToUserRoot',
                          [Reflection.BindingFlags]'NonPublic,Instance')
      if(!$persist){throw 'R080_ACTUAL_PERSISTENCE_METHOD_MISSING'}
      [void]$persist.Invoke($receiver,([object[]]@([string]$fixture)))
      $resultFile=Join-Path $fixture 'Logs/sensor_install_result.json'
      $logFile=Join-Path $fixture 'Logs/sensor_install.log'
      if(-not(Test-Path -LiteralPath $resultFile -PathType Leaf) -or
         -not(Test-Path -LiteralPath $logFile -PathType Leaf)){
        throw 'R080_ISOLATED_USER_STATUS_PERSIST_MISSING'
      }
      $saved=Get-Content -LiteralPath $resultFile -Raw|ConvertFrom-Json
      if($saved.Status -cne 'DEGRADED' -or
         $saved.Message -cne 'R080_HARMLESS_NONADMIN' -or
         -not([IO.File]::ReadAllText($logFile).Contains('R080_TEST_ONLY'))){
        throw 'R080_ISOLATED_USER_STATUS_CONTENT_WRONG'
      }
      'R080_ISOLATED_NORMAL_USER_LOG_AND_RESULT_PERSIST=PASS'
    }finally{
      if(Test-Path -LiteralPath $fixture){
        # Narrow owner-known fixture cleanup; never use the user AppRoot.
        [IO.Directory]::Delete($fixture,$true)
      }
    }
   }
  }finally{
  if($client){
   if(!$client.HasExited){try{$client.Kill();$client.WaitForExit(3000)|Out-Null}catch{}}
   $client.Dispose()
  }
  $receiver.Dispose()
 }
}
Verify-One 'valid'
Verify-One 'wrong_nonce'
Verify-One 'wrong_expected_pid'

# R080+R305: verify the ACTUAL protected-source receiver DACL at OS level.
# R305 refuses runas as a different administrator SID before sensor mutation.
$own=[Activator]::CreateInstance($receiverType,$true)
try{
    $pipeField=$receiverType.GetField('stream',
                         [Reflection.BindingFlags]'Instance,NonPublic')
    if(!$pipeField){throw 'R080_CURRENT_RECEIVER_PIPE_FIELD_MISSING'}
    $stream=[IO.Pipes.NamedPipeServerStream]$pipeField.GetValue($own)
    $aclRules=@($stream.GetAccessControl().GetAccessRules($true,$false,
                                  [Security.Principal.SecurityIdentifier]))
    $actualSid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    if($aclRules.Count -ne 1 -or
       $aclRules[0].IdentityReference.Value -cne $actualSid -or
       $aclRules[0].AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow -or
       ($aclRules[0].PipeAccessRights -band [IO.Pipes.PipeAccessRights]::FullControl) -ne
                            [IO.Pipes.PipeAccessRights]::FullControl){
        throw 'R080_BROAD_AUTHENTICATED_USER_DACL_REINTRODUCED'
    }
    'R080_EXACT_SID_ONLY_DACL_NO_ANY_AUTH_USERS=PASS'
}finally{$own.Dispose()}
