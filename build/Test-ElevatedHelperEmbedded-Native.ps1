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
# The current Helper is too large for a safe Windows command line.
# Verify the exact packed PE bytes and hash bound into the fixed bootstrap.
$packMethod=$type.GetMethod('PackTrustedSensorHelper',$flags,$null,[Type[]]@(),$null)
if(-not $packMethod){throw 'TBME_SENSOR_IPC_PE_GZIP_PACK_METHOD_MISSING'}
$packed=[byte[]]$packMethod.Invoke($null,$null)
if($packed.Length -lt 1000 -or $packed.Length -gt 120000){throw 'TBME_SENSOR_IPC_PE_GZIP_SIZE'}
$sha=[Security.Cryptography.SHA256]::Create()
try{$packedHash=[BitConverter]::ToString($sha.ComputeHash($packed)).Replace('-','')}finally{$sha.Dispose()}
if(-not $code.Contains($packedHash) -or
   -not $code.Contains('TBME_HELPER_PIPE_SHA256_MISMATCH') -or
   $code.Contains([Convert]::ToBase64String($packed)) -or
   $psi.Arguments.Length -gt 12064){
    throw 'TBME_SENSOR_IPC_PE_GZIP_PIPE_HASH_BOUNDARY'
}
$memory=[IO.MemoryStream]::new($packed)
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
 'Get-VerifiedSensorBackendEntries'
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
   foreach($name in (@('LibreHardwareMonitorLib.dll')+@(1..42|ForEach-Object{'fixture'+$_+'.dll'}))){
    $entry=$archive.CreateEntry($name)
    $content=[Text.Encoding]::UTF8.GetBytes('trusted-lib-bytes')
    $payload=$entry.Open()
    try{$payload.Write($content,0,$content.Length)}finally{$payload.Dispose()}
   }
  }finally{$archive.Dispose()}
 }finally{$disk.Dispose()}
 $trustedZipHash=(Get-FileHash -LiteralPath $zipPath).Hash
 $backend=Open-VerifiedSensorResource $zipPath $trustedZipHash
 try{
  $entries=Get-VerifiedSensorBackendEntries $backend
  if($entries.Count -ne 43 -or !$backend.CanRead -or $backend.Position -ne 0){throw 'TBME_PINNED_BACKEND_INVENTORY_OR_LEASE_MISMATCH'}
 }finally{$backend.Dispose()}
 $lib=@($entries|Where-Object Rel -ceq 'LibreHardwareMonitorLib.dll')
 if($lib.Count -ne 1 -or [Text.Encoding]::UTF8.GetString($lib[0].Bytes) -cne 'trusted-lib-bytes'){
  throw 'TBME_PINNED_BACKEND_EXTRACTION_MISMATCH'
 }
 $malicious=Join-Path $bench 'malicious-backend.zip'
 $disk=[IO.FileStream]::new($malicious,[IO.FileMode]::Create,
   [IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
 try{
  $archive=[IO.Compression.ZipArchive]::new($disk,[IO.Compression.ZipArchiveMode]::Create,$true)
  try{
   foreach($name in (@('../escape-marker.bin','LibreHardwareMonitorLib.dll')+@(1..41|ForEach-Object{'fixture'+$_+'.dll'}))){
    $entry=$archive.CreateEntry($name)
    $payload=$entry.Open()
    try{$payload.WriteByte(42)}finally{$payload.Dispose()}
   }
  }finally{$archive.Dispose()}
 }finally{$disk.Dispose()}
 $evilHash=(Get-FileHash -LiteralPath $malicious).Hash
 $evil=Open-VerifiedSensorResource $malicious $evilHash
 $evilDir=Join-Path $bench 'evil-root'
 [void][IO.Directory]::CreateDirectory($evilDir)
 $refused=$false
 try{
  try{$null=Get-VerifiedSensorBackendEntries $evil}
  catch{
   if($_.Exception.Message -like '*SENSOR_BACKEND_ZIP_UNSAFE_ENTRY*'){$refused=$true}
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
    'TaskbarMonitorEnhanced\.tbme-sensor-rollback',
    'SENSOR_JOURNAL_ALREADY_EXISTS',
    'SENSOR_JOURNAL_UNTRUSTED_WRITE_ACE',
    'SENSOR_JOURNAL_SNAPSHOT_HASH_MISMATCH',
    'Assert-SensorDurableJournal',
    'SENSOR_JOURNAL_REPLAY_FINAL_SHA_FAILED',
    'Test-SensorActivationFreshness $stateTs $script:SensorStartedUtc',
    'Test-SensorActivationFreshness $ts $script:SensorStartedUtc'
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
                   'Get-ProtectedSensorTreeInventory','Get-SensorJournalHash',
                   'Assert-SensorJournalRelative','Write-SensorJournalUnique',
                   'Assert-SensorDurableJournal','New-SensorDurableJournal',
                   'Get-SensorJournalTerminal','Write-SensorJournalTerminal',
                   'Restore-SensorJournalOldFilesOnly','Test-SensorActivationFreshness')){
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
 # Native production freshness predicate, no timing-dependent sleeps.
 $now=[datetime]::UtcNow
 $start=$now.AddSeconds(-5)
 $freshCases=@(
  @{Sample=$start;Start=$start;Accept=$true},
  @{Sample=$now;Start=$start;Accept=$true},
  @{Sample=$start.AddTicks(-1);Start=$start;Accept=$false},
  @{Sample=$now.AddTicks(1);Start=$start;Accept=$false},
  @{Sample=$now.AddSeconds(-15);Start=$now.AddSeconds(-20);Accept=$false},
  @{Sample=$now.AddSeconds(-14);Start=$now.AddSeconds(-20);Accept=$true}
 )
 foreach($c in $freshCases){
  if((Test-SensorActivationFreshness $c.Sample $c.Start $now) -ne $c.Accept){throw 'TBME_SENSOR_FRESHNESS_REGRESSION'}
 }
 'TBME_SENSOR_ACTIVATION_FRESHNESS_PASS Cases=6'
 # Exercise the exact durable journal against a second protected fixture.
 # No task, driver, actual installation, or live owner path is involved.
 $durable=Join-Path $fixture 'durable'
 $live=Join-Path $fixture 'synthetic-live'
 [void][IO.Directory]::CreateDirectory($live,$acl)
 $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
 $old=[Text.Encoding]::UTF8.GetBytes('OLD_FIXTURE_BYTES')
 $rows=@([pscustomobject]@{Rel='original.bin';Data=$old})
 New-SensorDurableJournal $durable $sid $rows '' @('original.bin','new.bin') $true
 if((Get-SensorJournalTerminal $durable $sid) -cne 'PREPARED'){throw 'TBME_JOURNAL_PREPARED_NOT_PERSISTED'}
 [IO.File]::WriteAllText((Join-Path $live 'original.bin'),'NEW_FIXTURE_BYTES')
 [IO.File]::WriteAllText((Join-Path $live 'new.bin'),'NEW_ONLY')
 $snapshot=Join-Path $durable 'files\original.bin'
 [IO.File]::WriteAllText($snapshot,'TAMPERED_FIXTURE_BYTES')
 $denied=$false
 try{$null=Assert-SensorDurableJournal $durable $sid}catch{
  if($_.Exception.Message -cne 'SENSOR_JOURNAL_SNAPSHOT_HASH_MISMATCH'){throw}
  $denied=$true
 }
 if(!$denied){throw 'TBME_DURABLE_TAMPER_NOT_REJECTED'}
 [IO.File]::WriteAllBytes($snapshot,$old)
 $null=Restore-SensorJournalOldFilesOnly $durable $sid $live
 if([IO.File]::ReadAllText((Join-Path $live 'original.bin')) -cne 'OLD_FIXTURE_BYTES' -or
    [IO.File]::Exists((Join-Path $live 'new.bin'))){throw 'TBME_DURABLE_REPLAY_BYTES_MISMATCH'}
 Write-SensorJournalTerminal $durable $sid 'ROLLED_BACK'
 Write-SensorJournalTerminal $durable $sid 'ROLLED_BACK'
 if((Get-SensorJournalTerminal $durable $sid) -cne 'ROLLED_BACK'){throw 'TBME_DURABLE_TERMINAL_NOT_PERSISTED'}
 $denied=$false
 try{Write-SensorJournalTerminal $durable $sid 'COMMITTED'}catch{
  if($_.Exception.Message -cne 'SENSOR_JOURNAL_TERMINAL_CONFLICT'){throw}
  $denied=$true
 }
 if(!$denied){throw 'TBME_DURABLE_CONFLICT_ACCEPTED'}
 'TBME_DURABLE_JOURNAL_FILE_REPLAY_AND_TERMINAL_PASS NO_TASK_RESTORE_OR_UAC'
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
