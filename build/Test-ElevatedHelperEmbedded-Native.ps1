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
  [Type[]]@([string],[string]),$null)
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
$psi=[Diagnostics.ProcessStartInfo]$builder.Invoke($null,
  [object[]]@([string]$pipeName,[string]$nonce))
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
$logAt=$roundtrip.IndexOf('New-Item -ItemType Directory -Force -Path $LogsRoot',[StringComparison]::Ordinal)
if($pinAt -lt 0 -or $logAt -le $pinAt -or $roundtrip.Contains('Start-Process -FilePath $PawnPayload') -or $roundtrip.Contains('Get-ChildItem -LiteralPath $BackendRoot -File -Recurse')){
    throw 'TBME_SENSOR_PAYLOAD_CUSTODY_REGRESSION'
}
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
    try{[void]$builder.Invoke($null,[object[]]@($badName,$badNonce))}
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
$firstWrite='New-Item -ItemType Directory -Force -Path $LogsRoot'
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
          $null,[object[]]@($name,$freshNonce))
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
