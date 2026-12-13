# Compile-reflection contract only. Never invokes Setup Main, update, install,
# UAC, registry writes, rollback, or the owner's live installation.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$SetupPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -eq 'Core'){throw 'RECOVERY_FENCE_REQUIRES_WINDOWS_POWERSHELL_NET48'}
$full=[IO.Path]::GetFullPath($SetupPath)
if([IO.Path]::GetFileName($full) -cne 'TaskbarMonitorEnhanced_Setup_1.7.10.exe'){throw 'RECOVERY_FENCE_WRONG_SETUP_NAME'}
$assembly=[Reflection.Assembly]::LoadFile($full)
$type=$assembly.GetType('SetupProgram',$true)
$flags=[Reflection.BindingFlags]'Static,Public,NonPublic'
$version=[string]$type.GetField('Version',$flags).GetRawConstantValue()
if($version -cne '1.7.10'){throw 'RECOVERY_FENCE_COMPILED_VERSION_MISMATCH'}
$guard=$type.GetMethod('AssertRecoveryVersionFence',$flags)
if($null -eq $guard){throw 'RECOVERY_FENCE_METHOD_MISSING'}
$accept=0;$reject=0
foreach($value in @('1.6.0','1.7.0','1.7.1','1.7.2','1.7.9','1.7.10')){
 [void]$guard.Invoke($null,[object[]]@($value,$value));$accept++
}
foreach($pair in @(@($null,'1.7.9'),@('1.7.10',$null),@($null,$null))){
 [void]$guard.Invoke($null,[object[]]@($pair[0],$pair[1]));$accept++
}
foreach($value in @('1.7.11','1.7.100','1.8.0','2.0.0','bad-semver')){
 foreach($side in @('state','registry')){
  $st=if($side -eq 'state'){$value}else{'1.7.9'}
  $rg=if($side -eq 'registry'){$value}else{'1.7.9'}
  $refused=$false
  try { [void]$guard.Invoke($null,[object[]]@($st,$rg)) }
  catch {
   if($_.Exception.ToString() -notmatch 'Newer installed product|Unrecognized installed version'){
    throw 'RECOVERY_FENCE_UNEXPECTED_EXCEPTION'
   }
   $refused=$true
  }
  if(!$refused){throw ('RECOVERY_FENCE_DOWNGRADE_ACCEPTED '+$side+' '+$value)}
  $reject++
 }
}
$path=Join-Path (Split-Path $PSScriptRoot -Parent) 'installer\TaskbarMonitorEnhanced_Setup.cs'
$source=[IO.File]::ReadAllText($path)
$at=$source.IndexOf('static SensorOutcome UpgradeExisting()', [StringComparison]::Ordinal)
if($at -lt 0){throw 'RECOVERY_FENCE_ENTRYPOINT_MISSING'}
$body=$source.Substring($at,[Math]::Min(900,$source.Length-$at))

# The read-only guard must not perform an additional check-then-read on a
# user-local state path. Only FileNotFoundException may bypass a missing file.
$methodAt=$source.IndexOf('static void RefuseNewerInstalledVersionBeforeRecovery()', [StringComparison]::Ordinal)
if($methodAt -lt 0){throw 'RECOVERY_FENCE_READ_GUARD_MISSING'}
$methodBody=$source.Substring($methodAt,[Math]::Min(900,$source.Length-$methodAt))

# Preserve the established installer state reader unmodified. It uses a
# specific legacy InvalidOperationException on truly absent state only.
# The pre-recovery guard must filter that exact error without catching
# unrelated identity, malformed-state or security exceptions.
if($source.IndexOf('throw new InvalidOperationException("Existing install_state missing; preserve data and refuse ambiguous upgrade.");',[StringComparison]::Ordinal) -lt 0 -or
   $methodBody.IndexOf('catch(InvalidOperationException error)',[StringComparison]::Ordinal) -lt 0 -or
   $methodBody.IndexOf('StringComparison.Ordinal',[StringComparison]::Ordinal) -lt 0){
 throw 'RECOVERY_FENCE_MISSING_STATE_SENTINEL_NOT_EXACT'
}
# Real hosted read-only missing-state fixture: no installs, no file or
# registry modifications. Never probe an already-installed user product.
$local=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
$stateFile=Join-Path $local 'TaskbarMonitorEnhanced\install_state.json'
if(-not (Test-Path -LiteralPath $stateFile)){
 $realMethod=$type.GetMethod('RefuseNewerInstalledVersionBeforeRecovery',$flags)
 if($null -eq $realMethod){throw 'RECOVERY_FENCE_REAL_METHOD_MISSING'}
 [void]$realMethod.Invoke($null,[object[]]@())
 Write-Output 'PASS_MISSING_STATE_WITHOUT_JOURNAL_MUTATION'
}

if($methodBody.Contains('File.Exists(UPath(')){throw 'RECOVERY_FENCE_STATE_CHECK_READ_RACE'}
if($methodBody.IndexOf('catch(FileNotFoundException)',[StringComparison]::Ordinal) -lt 0 -or
   $methodBody.IndexOf('CurrentInstalledVersion()', [StringComparison]::Ordinal) -lt 0){
 throw 'RECOVERY_FENCE_INTERRUPTED_STATE_NOT_PROTECTED'
}

$before=$body.IndexOf('RefuseNewerInstalledVersionBeforeRecovery();',[StringComparison]::Ordinal)
$after=$body.IndexOf('RecoverUpgradeStageIfAny();',[StringComparison]::Ordinal)
if($before -lt 0 -or $after -le $before){throw 'RECOVERY_FENCE_NOT_BEFORE_JOURNAL_REPLAY'}
Write-Output ('PASS_COMPILED_PRE_RECOVERY_VERSION_FENCE accepted='+$accept+' rejected='+$reject+' current='+$version+' no_install=true')
