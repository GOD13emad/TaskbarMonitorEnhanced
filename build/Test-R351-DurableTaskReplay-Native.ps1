[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$SourceRoot,[Parameter(Mandatory=$true)][string]$SetupPath)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
# Reuse the R337 durable function extraction and R351 isolated Scheduler
# witness. Only a genuine disposable GitHub-hosted PR targeting main may
# execute this fixture. The task and its trigger are disabled; the action
# points to inert bytes, not an executable. No product process or UAC.
if($PSVersionTable.PSEdition -cne 'Desktop' -or
   $env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or
   $env:RUNNER_OS -cne 'Windows' -or $env:GITHUB_REPOSITORY -cne 'GOD13emad/TaskbarMonitorEnhanced' -or
   $env:GITHUB_EVENT_NAME -cne 'pull_request' -or $env:GITHUB_BASE_REF -cne 'main' -or
   $env:GITHUB_REF -cnotmatch '^refs/pull/[0-9]+/merge$' -or
   $env:GITHUB_SHA -cnotmatch '^[0-9a-f]{40}$' -or $env:GITHUB_RUN_ID -cnotmatch '^[0-9]{5,20}$' -or
   $env:COMPUTERNAME -match '(?i)EMAD-PC|ALIEMAD|SAEID|LAPTOP'){
 throw 'R351_DURABLE_DISPOSABLE_GITHUB_PR_ONLY'
}
$repo=(Resolve-Path -LiteralPath $SourceRoot).Path
if((git -C $repo rev-parse HEAD).Trim() -cne $env:GITHUB_SHA){throw 'R351_DURABLE_HEAD_MISMATCH'}
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'R351_DURABLE_ADMIN_REQUIRED'}
$native=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
if(![string]::Equals((Get-Process -Id $PID).Path,$native,[StringComparison]::OrdinalIgnoreCase)){throw 'R351_DURABLE_SYSTEM_PS51_REQUIRED'}
$expectedSetup=Join-Path $repo 'build\_out\Setup\TaskbarMonitorEnhanced_Setup_1.7.10.exe'
if(![string]::Equals((Resolve-Path -LiteralPath $SetupPath).Path,$expectedSetup,[StringComparison]::OrdinalIgnoreCase)){throw 'R351_DURABLE_WRONG_BUILD_OUTPUT'}
$pf=[Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
$product=Join-Path $pf 'TaskbarMonitorEnhanced'
$broker=Join-Path $product 'SensorBroker'
$task='TaskbarMonitorEnhanced Sensor Broker'
$root=Join-Path ([IO.Path]::GetFullPath($env:RUNNER_TEMP)) ('R351-durable-'+$env:GITHUB_RUN_ID+'-'+$env:GITHUB_RUN_ATTEMPT)
$journal=Join-Path $root 'journal'
$app=Join-Path $root 'synthetic-owner'
$canary=Join-Path $root 'canary.txt'
Import-Module ScheduledTasks -ErrorAction Stop
if([IO.Directory]::Exists($root) -or [IO.Directory]::Exists($product) -or [IO.File]::Exists($product) -or
   @(Get-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction SilentlyContinue|Where-Object {$null -ne $_}).Count -or
   @(Get-Process TaskbarMonitorEnhanced,TaskbarMonitorSensorBroker,TaskbarMonitorSensorSupervisor -ErrorAction SilentlyContinue).Count){
 throw 'R351_DURABLE_PREEXISTING_STATE_REFUSED'
}
$asm=[Reflection.Assembly]::LoadFrom($expectedSetup)
$stream=$asm.GetManifestResourceStream('Payload.TBME_Setup_Elevated_Helper.ps1')
if(!$stream){throw 'R351_DURABLE_PE_RESOURCE_MISSING'}
$reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8)
try{$embedded=$reader.ReadToEnd()}finally{$reader.Dispose()}
$normalize={param($x)$x.Replace(([string][char]13+[char]10),[string][char]10).TrimStart([char]0xFEFF).TrimEnd()}
$source=[IO.File]::ReadAllText((Join-Path $repo 'installer\TBME_Setup_Elevated_Helper.ps1'))
if((& $normalize $embedded) -cne (& $normalize $source)){throw 'R351_DURABLE_EXACT_PE_SOURCE_MISMATCH'}
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($embedded,[ref]$tokens,[ref]$errors)
if($errors.Count){throw 'R351_DURABLE_HELPER_PARSE'}
$classes=@($ast.FindAll({param($n)$n -is [Management.Automation.Language.StringConstantExpressionAst] -and
 $n.Value.Contains('public sealed class TBMEProtectedBrokerLease : IDisposable') -and
 $n.Value.Contains('public sealed class TBMEProtectedBrokerTreeLease : IDisposable')},$true))
if($classes.Count -ne 1){throw 'R351_DURABLE_NATIVE_CLASS_COUNT'}
Add-Type -TypeDefinition $classes[0].Value -ErrorAction Stop
$names=@('Assert-SensorBoundaryNoReparse','Get-SensorJournalHash','Assert-SensorJournalRelative',
 'Assert-SensorJournalTrustedAcl','Write-SensorJournalUnique','Assert-SensorDurableJournal',
 'New-SensorDurableJournal','Get-SensorJournalTerminal','Write-SensorJournalTerminal',
 'Restore-SensorJournalOldFilesOnly','Assert-SensorRetiredJournalSafe','Finish-SensorRetiredJournal',
 'Finish-SensorTerminalJournal','Resume-SensorCompletedJournal','Resolve-SensorPriorTaskPrincipalSid',
 'Assert-SensorTrustedOldTaskXml','Test-SensorOwnedTaskRegistration','Restore-SensorJournalPriorLayerAndTask',
 'Resume-SensorPendingJournal')
$defs=@($ast.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in $names},$true))
if($defs.Count -ne $names.Count){throw 'R351_DURABLE_PRODUCTION_FUNCTION_COUNT'}
. ([scriptblock]::Create(($defs|ForEach-Object{$_.Extent.Text}) -join [Environment]::NewLine))
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$admin=[Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$system=[Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$acl=[Security.AccessControl.DirectorySecurity]::new()
$acl.SetOwner($admin);$acl.SetAccessRuleProtection($true,$false)
foreach($id in @($admin,$system)){
 [void]$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($id,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
}
$createdRoot=$false;$createdProduct=$false;$createdBroker=$false;$taskOwned=$false
$oldXml='';$newXml='';$failure='';$cleanup=@()
$checks=[Collections.Generic.List[string]]::new()
function Check([string]$label){$checks.Add($label);Write-Output ('PASS '+$label)}
function New-InertTaskXml([string]$description){
 $command=[Security.SecurityElement]::Escape((Join-Path $broker 'TaskbarMonitorSensorSupervisor.exe'))
 return @"
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
<RegistrationInfo><Description>$description</Description></RegistrationInfo>
<Triggers><LogonTrigger><Enabled>false</Enabled><UserId>$sid</UserId></LogonTrigger></Triggers>
<Principals><Principal id="Author"><UserId>$sid</UserId><LogonType>InteractiveToken</LogonType><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
<Settings><Enabled>false</Enabled><AllowStartOnDemand>false</AllowStartOnDemand><ExecutionTimeLimit>PT1M</ExecutionTimeLimit></Settings>
<Actions Context="Author"><Exec><Command>$command</Command></Exec></Actions>
</Task>
"@
}
try{
 [void][IO.Directory]::CreateDirectory($root,$acl);$createdRoot=$true
 [void][IO.Directory]::CreateDirectory($app,$acl)
 [IO.File]::WriteAllText($canary,'R351_DURABLE_CANARY')
 [void][IO.Directory]::CreateDirectory($product,$acl);$createdProduct=$true
 [void][IO.Directory]::CreateDirectory($broker,$acl);$createdBroker=$true
 Assert-SensorJournalTrustedAcl $root $true
 Assert-SensorJournalTrustedAcl $broker $true
 $rows=@(
  [pscustomobject]@{Rel='.tbme-owner.sid';Data=[Text.Encoding]::UTF8.GetBytes($sid)},
  [pscustomobject]@{Rel='TaskbarMonitorSensorSupervisor.exe';Data=[Text.Encoding]::UTF8.GetBytes('R351_OLD_INERT_SUPERVISOR')},
  [pscustomobject]@{Rel='TaskbarMonitorSensorBroker.exe';Data=[Text.Encoding]::UTF8.GetBytes('R351_OLD_INERT_BROKER')}
 )
 foreach($row in $rows){[IO.File]::WriteAllBytes((Join-Path $broker $row.Rel),$row.Data)}
 $xml=New-InertTaskXml 'R351_DURABLE_OLD'
 if(!(Assert-SensorTrustedOldTaskXml $xml $sid $broker $app)){throw 'R351_OLD_XML_REJECTED'}
 Register-ScheduledTask -TaskPath '\' -TaskName $task -Xml $xml -ErrorAction Stop|Out-Null
 $taskOwned=$true
 $oldXml=[string](Export-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop)
 if(!(Test-SensorOwnedTaskRegistration $task $sid $broker $app) -or
    (Get-ScheduledTask -TaskPath '\' -TaskName $task).State -ne 'Disabled'){throw 'R351_OLD_TASK_NOT_DISABLED'}
 Check 'EXACT_PRIOR_DISABLED_TASK_AND_OWNER_SNAPSHOT'
 $newNames=@($rows|ForEach-Object{$_.Rel})+@('new-only.bin')
 New-SensorDurableJournal $journal $sid $rows $oldXml $newNames $true
 if((Get-SensorJournalTerminal $journal $sid) -cne 'PREPARED'){throw 'R351_PREPARED_NOT_DURABLE'}
 [IO.File]::WriteAllText((Join-Path $broker 'TaskbarMonitorSensorSupervisor.exe'),'R351_NEW_INERT_SUPERVISOR')
 [IO.File]::WriteAllText((Join-Path $broker 'new-only.bin'),'R351_NEW_ONLY')
 $xml=New-InertTaskXml 'R351_DURABLE_NEW'
 if(!(Assert-SensorTrustedOldTaskXml $xml $sid $broker $app)){throw 'R351_NEW_XML_REJECTED'}
 if(!(Test-SensorOwnedTaskRegistration $task $sid $broker $app) -or
    [string](Export-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop) -cne $oldXml){throw 'R351_TASK_CHANGED_BEFORE_FIXTURE_REPLACEMENT'}
 Register-ScheduledTask -TaskPath '\' -TaskName $task -Xml $xml -Force -ErrorAction Stop|Out-Null
 $newXml=[string](Export-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop)
 if($newXml -ceq $oldXml -or (Get-ScheduledTask -TaskPath '\' -TaskName $task).State -ne 'Disabled'){throw 'R351_NEW_TASK_NOT_DISABLED_OR_DIFFERENT'}
 Check 'PREPARED_CRASH_STATE_WITH_DIFFERENT_DISABLED_TASK'
 if((Resume-SensorPendingJournal $journal $sid $broker $app $task) -cne 'PREVIOUS_LAYER_RESTORED'){throw 'R351_DURABLE_REPLAY_FAILED'}
 $restored=[string](Export-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop)
 if($restored -cne $oldXml -or (Get-ScheduledTask -TaskPath '\' -TaskName $task).State -ne 'Disabled'){throw 'R351_SCHEDULER_EXACT_READBACK_FAILED'}
 foreach($row in $rows){
  if((Get-FileHash -LiteralPath (Join-Path $broker $row.Rel) -Algorithm SHA256).Hash -cne (Get-SensorJournalHash $row.Data)){throw 'R351_OLD_FILE_HASH_MISMATCH'}
 }
 if([IO.File]::Exists((Join-Path $broker 'new-only.bin')) -or [IO.Directory]::Exists($journal) -or [IO.Directory]::Exists($journal+'-retired')){throw 'R351_DURABLE_REPLAY_RESIDUE'}
 if([IO.File]::ReadAllText($canary) -cne 'R351_DURABLE_CANARY'){throw 'R351_OUTSIDE_CANARY_CHANGED'}
 Check 'ACTUAL_SCHEDULER_XML_AND_FILES_RESTORED_JOURNAL_RETIRED_CANARY_UNCHANGED'
}catch{$failure=$_.Exception.ToString()}
finally{
 # Remove only the task created by this fixture and only if its exact
 # disabled prior/new XML still matches. Leave unexpected state untouched.
 if($taskOwned){
  try{
   $current=@(Get-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction SilentlyContinue|Where-Object {$null -ne $_})
   if($current.Count -eq 1){
    $currentXml=[string](Export-ScheduledTask -TaskPath '\' -TaskName $task -ErrorAction Stop)
    if($current[0].State -ne 'Disabled' -or $currentXml -notin @($oldXml,$newXml)){throw 'R351_CLEANUP_UNKNOWN_TASK'}
    Unregister-ScheduledTask -TaskPath '\' -TaskName $task -Confirm:$false -ErrorAction Stop
   }elseif($current.Count -ne 0){throw 'R351_CLEANUP_MULTIPLE_TASKS'}
  }catch{$cleanup+=($_.Exception.Message)}
 }
 if($createdBroker -and $cleanup.Count -eq 0){
  try{
   Assert-SensorBoundaryNoReparse $broker
   foreach($member in @([IO.Directory]::EnumerateFileSystemEntries($broker))){
    if([IO.Path]::GetFileName($member) -notin @('.tbme-owner.sid','TaskbarMonitorSensorSupervisor.exe','TaskbarMonitorSensorBroker.exe','new-only.bin') -or
       ([IO.File]::GetAttributes($member) -band ([IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint))){throw 'R351_CLEANUP_UNEXPECTED_MEMBER'}
   }
   foreach($member in @([IO.Directory]::EnumerateFiles($broker))){[IO.File]::Delete($member)}
   [IO.Directory]::Delete($broker,$false)
  }catch{$cleanup+=($_.Exception.Message)}
 }
 if($createdProduct -and $cleanup.Count -eq 0){try{Assert-SensorBoundaryNoReparse $product;[IO.Directory]::Delete($product,$false)}catch{$cleanup+=($_.Exception.Message)}}
 if($createdRoot){
  $receipt=[ordered]@{Schema=1;Revision='R351-durable';SourceCommit=$env:GITHUB_SHA;Checks=@($checks.ToArray());
   Failure=$failure;Cleanup=@($cleanup);ActualTaskRegisteredAndRestored=($checks.Count -eq 3);ActualTaskExecuted=$false;ActualUacPerformed=$false;OwnerHostTouched=$false}
  [IO.File]::WriteAllText((Join-Path $root 'R351_DURABLE_TASK_REPLAY.json'),($receipt|ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($false))
 }
}
if($failure -or $cleanup.Count -or $checks.Count -ne 3){throw ('R351_DURABLE_NOT_ACCEPTED '+$failure+' '+($cleanup -join ';'))}
'R351_DURABLE_TASK_REPLAY=PASS NO_TASK_EXECUTION_OR_UAC'