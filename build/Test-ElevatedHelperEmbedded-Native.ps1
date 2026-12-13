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
if(-not $psi.Arguments.StartsWith($prefix,[StringComparison]::Ordinal) -or
   $psi.Arguments.Length -gt 31000 -or $psi.Arguments.Contains('-File ')) {
    throw 'TBME_SENSOR_IPC_DYNAMIC_PROCESS_ARGUMENTS'
}
$code=[Text.Encoding]::Unicode.GetString(
  [Convert]::FromBase64String($psi.Arguments.Substring($prefix.Length)))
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
if($roundtrip -cne $original){throw 'TBME_SENSOR_IPC_PE_RESOURCE_NOT_EXACT'}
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
# Real non-elevated OS PowerShell child using the EXACT production
# compiled encoded bootstrap and PE resource; unresolvable fake Windows
# principal must fail before ANY shared task/driver/process mutation.
# All diagnostic outputs and optional hostile marker are constrained to an
# ephemeral Github-hosted worker RUNNER_TEMP fixture.
if([string]::IsNullOrWhiteSpace($env:RUNNER_TEMP) -or
   $env:GITHUB_RUN_ID -cnotmatch '^[0-9]{5,20}
    throw 'TBME_SENSOR_IPC_DISPOSABLE_RUNNER_PROVENANCE_ABSENT'
}
function CheckRealNonElevatedChild([int]$padding) {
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
        $resultFile=Join-Path $fakeApp 'Logs\sensor_install_result.json'
        if(-not [IO.File]::Exists($resultFile)){
            throw ('TBME_SENSOR_IPC_NO_FAIL_CLOSED_RESULT: '+$errorText+' '+$outputText)
        }
        $state=Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json
        if($child.ExitCode -ne 0 -or
           $state.Status -cne 'DEGRADED_OTHER_USER_SENSOR_LAYER_PRESERVED' -or
           -not ([string]$state.Message).Contains('UNVERIFIED_MACHINEWIDE_SENSOR_OWNERSHIP_') -or
           [IO.File]::Exists($marker)) {
            throw ('TBME_SENSOR_IPC_REAL_HOSTILE_DATA_NOT_REJECTED: exit='+
                   $child.ExitCode+' status='+$state.Status+' stderr='+$errorText)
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
'TBME_SENSOR_IPC_NO_CALLER_COMMAND_SOURCE_PASS Cases='+$checks+' NO_UAC_OR_OWNER_MUTATION'
 -or
   $env:GITHUB_RUN_ATTEMPT -cnotmatch '^[0-9]{1,10}
    throw 'TBME_SENSOR_IPC_DISPOSABLE_RUNNER_PROVENANCE_ABSENT'
}
function CheckRealNonElevatedChild([int]$padding) {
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
        $resultFile=Join-Path $fakeApp 'Logs\sensor_install_result.json'
        if(-not [IO.File]::Exists($resultFile)){
            throw ('TBME_SENSOR_IPC_NO_FAIL_CLOSED_RESULT: '+$errorText+' '+$outputText)
        }
        $state=Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json
        if($child.ExitCode -ne 0 -or
           $state.Status -cne 'DEGRADED_OTHER_USER_SENSOR_LAYER_PRESERVED' -or
           -not ([string]$state.Message).Contains('UNVERIFIED_MACHINEWIDE_SENSOR_OWNERSHIP_') -or
           [IO.File]::Exists($marker)) {
            throw ('TBME_SENSOR_IPC_REAL_HOSTILE_DATA_NOT_REJECTED: exit='+
                   $child.ExitCode+' status='+$state.Status+' stderr='+$errorText)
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
'TBME_SENSOR_IPC_NO_CALLER_COMMAND_SOURCE_PASS Cases='+$checks+' NO_UAC_OR_OWNER_MUTATION'

) {
    throw 'TBME_SENSOR_IPC_DISPOSABLE_RUNNER_PROVENANCE_ABSENT'
}
function CheckRealNonElevatedChild([int]$padding) {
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
        $resultFile=Join-Path $fakeApp 'Logs\sensor_install_result.json'
        if(-not [IO.File]::Exists($resultFile)){
            throw ('TBME_SENSOR_IPC_NO_FAIL_CLOSED_RESULT: '+$errorText+' '+$outputText)
        }
        $state=Get-Content -LiteralPath $resultFile -Raw | ConvertFrom-Json
        if($child.ExitCode -ne 0 -or
           $state.Status -cne 'DEGRADED_OTHER_USER_SENSOR_LAYER_PRESERVED' -or
           -not ([string]$state.Message).Contains('UNVERIFIED_MACHINEWIDE_SENSOR_OWNERSHIP_') -or
           [IO.File]::Exists($marker)) {
            throw ('TBME_SENSOR_IPC_REAL_HOSTILE_DATA_NOT_REJECTED: exit='+
                   $child.ExitCode+' status='+$state.Status+' stderr='+$errorText)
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
'TBME_SENSOR_IPC_NO_CALLER_COMMAND_SOURCE_PASS Cases='+$checks+' NO_UAC_OR_OWNER_MUTATION'
