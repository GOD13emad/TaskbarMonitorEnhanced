[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
# Non-elevated, isolated real-CreateProcess witness for the exact production
# R321/R327 update process builder. Execute only a Microsoft-signed harmless
# Windows console utility renamed to the expected product filename.
# Never run the real product, install a driver, invoke UAC or touch owner data.
$repo=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if($PSVersionTable.PSEdition -cne 'Desktop' -or
   $env:GITHUB_ACTIONS -cne 'true' -or
   ($env:GITHUB_EVENT_NAME -cne 'pull_request' -and $env:GITHUB_EVENT_NAME -cne 'push') -or
   $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or
   $env:RUNNER_OS -cne 'Windows' -or
   $env:GITHUB_REPOSITORY -cne 'GOD13emad/TaskbarMonitorEnhanced' -or
   ($env:GITHUB_REF -cne 'refs/heads/main' -and $env:GITHUB_REF -cnotmatch '^refs/pull/[0-9]+/merge$') -or
   ($env:GITHUB_EVENT_NAME -ceq 'pull_request' -and $env:GITHUB_BASE_REF -cne 'main') -or
   $env:GITHUB_RUN_ID -cnotmatch '^[0-9]{5,20}$' -or
   $env:GITHUB_SHA -cnotmatch '^[0-9a-f]{40}$' -or
   (git -C $repo rev-parse HEAD).Trim() -cne $env:GITHUB_SHA -or
   $env:COMPUTERNAME -match '(?i)EMAD-PC|ALIEMAD|SAEID|LAPTOP'){
 throw 'R327_ACTUAL_PROCESS_DISPOSABLE_GITHUB_HOSTED_ONLY'
}
$source=Join-Path ([Environment]::SystemDirectory) 'whoami.exe'
$setup=Join-Path $repo 'build\_out\App\TaskbarMonitorEnhanced.exe'
if(-not [IO.File]::Exists($source) -or -not [IO.File]::Exists($setup)){
 throw 'R327_SIGNED_WINDOWS_EXECUTABLE_OR_EXACT_SETUP_MISSING'
}
$auth=Get-AuthenticodeSignature -LiteralPath $source
if($auth.Status -ne [Management.Automation.SignatureStatus]::Valid){
 throw 'R327_WINDOWS_SYSTEM_WITNESS_NOT_SIGNED'
}
$root=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')
$fixture=Join-Path $root ('tbme_r327_launch_'+$env:GITHUB_RUN_ID+'_'+$env:GITHUB_RUN_ATTEMPT)
if([IO.Directory]::Exists($fixture) -or [IO.File]::Exists($fixture) -or
   -not [string]::Equals([IO.Path]::GetDirectoryName($fixture),$root,
                         [StringComparison]::OrdinalIgnoreCase)){
 throw 'R327_TEST_FIXTURE_PREEXISTING_OR_WRONG_ROOT'
}
$flags=[Reflection.BindingFlags]'Static,NonPublic'
$assembly=[Reflection.Assembly]::LoadFile([IO.Path]::GetFullPath($setup))
$type=$assembly.GetType('TaskbarMonitorEnhanced.UpdateManager',$true)
$pinAnc=$type.GetMethod('PinUpdateLaunchAncestors',$flags,$null,
 [Type[]]@([string]),$null)
$openPin=$type.GetMethod('OpenPinnedVerifiedUpdateForLaunch',$flags,$null,
 [Type[]]@([string],[string],[string]),$null)
$build=$type.GetMethod('StartPinnedUpdateProcess',$flags,$null,
 [Type[]]@([IO.FileStream],[string]),$null)
if($null -eq $pinAnc -or $null -eq $openPin -or $null -eq $build){
 throw 'R327_PRODUCT_PRODUCTION_LAUNCH_PRIMITIVES_MISSING'
}
$created=$false
$pin=$null;$leaf=$null;$child=$null
try{
 [void][IO.Directory]::CreateDirectory($fixture)
 $created=$true
 $exe=Join-Path $fixture 'TaskbarMonitorEnhanced_Setup_1.7.10.exe'
 [IO.File]::Copy($source,$exe,$false)
 if((Get-AuthenticodeSignature -LiteralPath $exe).Status -ne
    [Management.Automation.SignatureStatus]::Valid){
  throw 'R327_STAGED_OS_PE_SIGNATURE_INVALID'
 }
 $expected=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash
 if($expected -cnotmatch '^[0-9A-F]{64}$'){
  throw 'R327_TEST_PE_SHA_MISSING'
 }
 $pin=[IDisposable]$pinAnc.Invoke($null,[object[]]@([string]$exe))
 $leaf=[IO.FileStream]$openPin.Invoke($null,[object[]]@(
  [string]$exe,[string]$fixture,[string]('sha256:'+$expected)))
 if($null -eq $leaf -or -not $leaf.CanRead){
  throw 'R327_PRODUCT_PINNED_PE_NOT_OPEN'
 }
 $wrongHashRejected=$false
 try{
  $bad=$openPin.Invoke($null,[object[]]@([string]$exe,[string]$fixture,[string]('sha256:'+('0'*64))))
  if($bad){$bad.Dispose()}
 }catch{
  $e=$_.Exception;while($e.InnerException){$e=$e.InnerException}
  if($e -is [IO.InvalidDataException]){$wrongHashRejected=$true}else{throw}
 }
 if(-not $wrongHashRejected){throw 'R327_WRONG_DIGEST_ACCEPTED'}
 $wrongRootRejected=$false
 try{
  $bad=$openPin.Invoke($null,[object[]]@([string]$exe,[string]$root,[string]('sha256:'+$expected)))
  if($bad){$bad.Dispose()}
 }catch{
  $e=$_.Exception;while($e.InnerException){$e=$e.InnerException}
  if($e -is [IO.InvalidDataException]){$wrongRootRejected=$true}else{throw}
 }
 if(-not $wrongRootRejected){throw 'R327_FOREIGN_ROOT_ACCEPTED'}
 $renameDenied=$false
 try{[IO.File]::Move($exe,($exe+'.moved'))}
 catch [IO.IOException]{$renameDenied=$true}
 catch [UnauthorizedAccessException]{$renameDenied=$true}
 if(-not $renameDenied){throw 'R327_PINNED_UPDATE_RENAME_ALLOWED'}
 $writeDenied=$false
 try{$write=[IO.File]::Open($exe,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::ReadWrite);$write.Dispose()}
 catch [IO.IOException]{$writeDenied=$true}
 catch [UnauthorizedAccessException]{$writeDenied=$true}
 if(-not $writeDenied){throw 'R327_PINNED_UPDATE_WRITE_ALLOWED'}
 $target=Join-Path $fixture 'junction-target'
 $junction=Join-Path $fixture 'junction-alias'
 [void][IO.Directory]::CreateDirectory($target)
 try{
  New-Item -ItemType Junction -Path $junction -Target $target -ErrorAction Stop|Out-Null
  $junctionDenied=$false
  try{
   $bad=$pinAnc.Invoke($null,[object[]]@([string](Join-Path $junction 'TaskbarMonitorEnhanced_Setup_1.7.10.exe')))
   if($bad){$bad.Dispose()}
  }catch{
   $e=$_.Exception;while($e.InnerException){$e=$e.InnerException}
   if($e -is [IO.IOException]){$junctionDenied=$true}else{throw}
  }
  if(-not $junctionDenied){throw 'R327_REDIRECTED_UPDATE_ANCESTOR_ACCEPTED'}
 }finally{
  if([IO.Directory]::Exists($junction)){[IO.Directory]::Delete($junction,$false)}
 }
 'R327_UPDATE_WRONG_HASH_ROOT_RENAME_WRITE_JUNCTION_NEGATIVES=PASS'
 # Invoke the exact production CreateProcessW implementation with the held leases.
 # GetExitCodeProcess and WaitForSingleObject use the returned kernel process handle.
 Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class TBMEUpdateWitness {
 [DllImport("kernel32.dll",SetLastError=true)]
 public static extern uint WaitForSingleObject(SafeWaitHandle h,uint ms);
 [DllImport("kernel32.dll",SetLastError=true)]
 public static extern bool GetExitCodeProcess(SafeWaitHandle h,out uint code);
 [DllImport("kernel32.dll",SetLastError=true)]
 public static extern bool TerminateProcess(SafeWaitHandle h,uint code);
}
'@
 $child=[Microsoft.Win32.SafeHandles.SafeWaitHandle]$build.Invoke($null,[object[]]@(
  [IO.FileStream]$leaf,[string]$fixture))
 if($null -eq $child -or $child.IsInvalid){throw 'R327_ACTUAL_CREATEPROCESS_FAILED'}
 if([TBMEUpdateWitness]::WaitForSingleObject($child,10000) -ne 0){
  throw 'R327_ACTUAL_CREATEPROCESS_TIMEOUT'
 }
 [uint32]$exitCode=0
 if(-not [TBMEUpdateWitness]::GetExitCodeProcess($child,[ref]$exitCode) -or $exitCode -ne 0){
  throw 'R327_ACTUAL_CREATEPROCESS_NONZERO_EXIT'
 }
 $child.Dispose();$child=$null
 if((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -cne $expected){
  throw 'R327_PINNED_BINARY_CHANGED_DURING_CREATEPROCESS'
 }
 'R327_REAL_PINNED_UPDATE_CREATEPROCESS_SIGNED_SYSTEM_PE=PASS'
 'R327_EXPLICIT_NATIVE_APPLICATION_FIXED_ARGV0=PASS'
}finally{
 if($child){
  if([TBMEUpdateWitness]::WaitForSingleObject($child,0) -ne 0){try{[void][TBMEUpdateWitness]::TerminateProcess($child,1);[void][TBMEUpdateWitness]::WaitForSingleObject($child,2000)}catch{}}
  $child.Dispose()
 }
 if($leaf){$leaf.Dispose()}
 if($pin){$pin.Dispose()}
 if($created){
  # Fixture was proven absent and a direct RUNNER_TEMP child before creation.
  [IO.Directory]::Delete($fixture,$true)
  if([IO.Directory]::Exists($fixture)){throw 'R327_FIXTURE_CLEANUP_FAILED'}
 }
}

# R328: exact immutable release identity and manifest checks, no network,
# installed product, repair execution, UAC, or real product mutation.
$releaseReader=$type.GetMethod('ReadRepairReleaseDigests',$flags)
$manifestReader=$type.GetMethod('ReadRepairMainDigest',$flags)
$resolveRepair=$type.GetMethod('ResolveRepairPath',$flags)
if(-not $releaseReader -or -not $manifestReader -or -not $resolveRepair){throw 'R328_REPAIR_METHODS_MISSING'}
$version='1.7.10'
$setupName='TaskbarMonitorEnhanced_Setup_1.7.10.exe'
$manifestName='RELEASE_MANIFEST_v1.7.10.json'
$prefix='https://github.com/GOD13emad/TaskbarMonitorEnhanced/releases/download/v1.7.10/'
$mainHash='A'*64
$setupHash='B'*64
$manifest=[ordered]@{Schema=2;Product='Taskbar Monitor Enhanced';Version=$version;Tag='v1.7.10';RuntimeOutputs=@(
 [ordered]@{Name='TaskbarMonitorEnhanced.exe';SHA256=$mainHash},
 [ordered]@{Name=$setupName;SHA256=$setupHash}
)}
function RepairManifestBytes($obj){return ,([Text.Encoding]::UTF8.GetBytes(($obj|ConvertTo-Json -Depth 8 -Compress)))}
function RepairDigest([byte[]]$bytes){
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return 'sha256:'+([BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','').ToLowerInvariant())}finally{$sha.Dispose()}
}
[byte[]]$bytes=RepairManifestBytes $manifest
$setupDigest='sha256:'+$setupHash
$manifestDigest=RepairDigest $bytes
$release=[ordered]@{tag_name='v1.7.10';html_url='https://github.com/GOD13emad/TaskbarMonitorEnhanced/releases/tag/v1.7.10';immutable=$true;draft=$false;prerelease=$false;assets=@(
 [ordered]@{name=$setupName;digest=$setupDigest;browser_download_url=($prefix+$setupName)},
 [ordered]@{name=$manifestName;digest=$manifestDigest;browser_download_url=($prefix+$manifestName)}
)}
function RepairReleaseJson{return ($release|ConvertTo-Json -Depth 8 -Compress)}
# Windows PowerShell 5.1 wraps pipeline-produced strings/arrays in PSObject.
# Reflection requires the actual CLR types; preserve each argument as one slot.
function InvokeRepairNative([Reflection.MethodInfo]$method,[object[]]$values){
 $native=[object[]]::new($values.Length)
 for($i=0;$i -lt $values.Length;$i++){
  if($null -ne $values[$i]){$native[$i]=$values[$i].PSObject.BaseObject}
 }
 return ,($method.Invoke($null,$native))
}
function AssertRepairRefused([scriptblock]$operation,[string]$label){
 $rejected=$false
 try{$null=& $operation}catch{
  $e=$_.Exception;while($e.InnerException){$e=$e.InnerException}
  if($e -is [IO.InvalidDataException]){$rejected=$true}else{throw}
 }
 if(-not $rejected){throw ('R328_EXPECTED_REJECTION_'+$label)}
}
$pair=(InvokeRepairNative $releaseReader ([object[]]@((RepairReleaseJson),$version)))
if($pair.Length -ne 2 -or $pair[0] -cne $setupDigest -or $pair[1] -cne $manifestDigest){throw 'R328_RELEASE_DIGEST_PAIR_INVALID'}
$mainDigest=(InvokeRepairNative $manifestReader ([object[]]@($bytes,$version,$setupDigest,$manifestDigest)))
if($mainDigest -cne ('sha256:'+$mainHash)){throw 'R328_MAIN_DIGEST_MISMATCH'}
$release.immutable=$false
AssertRepairRefused {(InvokeRepairNative $releaseReader ([object[]]@((RepairReleaseJson),$version)))} 'MUTABLE'
$release.immutable=$true
$release.draft=$true
AssertRepairRefused {(InvokeRepairNative $releaseReader ([object[]]@((RepairReleaseJson),$version)))} 'DRAFT'
$release.draft=$false
$release.prerelease=$true
AssertRepairRefused {(InvokeRepairNative $releaseReader ([object[]]@((RepairReleaseJson),$version)))} 'PRERELEASE'
$release.prerelease=$false
AssertRepairRefused {(InvokeRepairNative $releaseReader ([object[]]@((RepairReleaseJson),'1.7.11')))} 'WRONG_VERSION'
$release.assets[0].browser_download_url='https://example.invalid/'+$setupName
AssertRepairRefused {(InvokeRepairNative $releaseReader ([object[]]@((RepairReleaseJson),$version)))} 'FOREIGN_ASSET'
$release.assets[0].browser_download_url=$prefix+$setupName
$release.assets+=@($release.assets[0])
AssertRepairRefused {(InvokeRepairNative $releaseReader ([object[]]@((RepairReleaseJson),$version)))} 'DUPLICATE_ASSET'
AssertRepairRefused {(InvokeRepairNative $manifestReader ([object[]]@($bytes,$version,$setupDigest,('sha256:'+('0'*64)))))} 'WRONG_MANIFEST_HASH'
AssertRepairRefused {(InvokeRepairNative $manifestReader ([object[]]@($bytes,$version,('sha256:'+('0'*64)),$manifestDigest)))} 'WRONG_SETUP_HASH'
$manifest.RuntimeOutputs+=@($manifest.RuntimeOutputs[0])
[byte[]]$duplicate=RepairManifestBytes $manifest
AssertRepairRefused {(InvokeRepairNative $manifestReader ([object[]]@($duplicate,$version,$setupDigest,(RepairDigest $duplicate))))} 'DUPLICATE_MAIN'
AssertRepairRefused {(InvokeRepairNative $resolveRepair ([object[]]@((Join-Path $root 'foreign\Uninstall.exe'),$fixture,'Uninstall.exe')))} 'FOREIGN_REPAIR_PATH'
'R328_IMMUTABLE_REPAIR_RELEASE_AND_MANIFEST_ADMISSION=PASS'
'R328_REPAIR_NEGATIVE_CASES=10 NO_REPAIR_EXECUTION_OR_UAC'
