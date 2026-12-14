[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$AppPath,
 [Parameter(Mandatory=$true)][string]$SourceRoot,
 [switch]$HostedGuest
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($PSVersionTable.PSEdition -cne 'Desktop'){throw 'R399_REQUIRES_WINDOWS_POWERSHELL_51'}
if($HostedGuest -and ($env:GITHUB_ACTIONS -cne 'true' -or
 $env:RUNNER_OS -cne 'Windows' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted')){
 throw 'R399_NOT_DISPOSABLE_HOST'
}
$root=(Resolve-Path -LiteralPath $SourceRoot).Path
$app=(Resolve-Path -LiteralPath $AppPath).Path
if(![string]::Equals($app,(Join-Path $root 'build\_out\App\TaskbarMonitorEnhanced.exe'),[StringComparison]::OrdinalIgnoreCase)){
 throw 'R399_APP_NOT_EXACT_BUILD_OUTPUT'
}
$source=[IO.File]::ReadAllText((Join-Path $root 'src\TaskbarMonitorEnhanced.cs'))
if(([regex]::Matches($source,[regex]::Escape('OwnerShellOpen.OpenOwnerFolder(AppPaths.Logs);'))).Count -ne 2 -or
 ([regex]::Matches($source,[regex]::Escape('OwnerShellOpen.OpenOwnerFolder(AppPaths.Root);'))).Count -ne 1 -or
 !$source.Contains('OpenPinnedTarget(admitted);') -or
 !$source.Contains('ShellExecuteNative(IntPtr.Zero,"open",file,null,null,1)') -or
 $source.Contains('ExplorerFolderLauncher')){
 throw 'R399_OWNER_SHELL_PRODUCTION_CALL_BOUNDARY'
}
$workspace=[IO.File]::ReadAllText((Join-Path $root 'src\MonitorWorkspace.cs'))
if(([regex]::Matches($source,[regex]::Escape('OwnerShellOpen.OpenSystemTaskManager();'))).Count -ne 1 -or
 ([regex]::Matches($workspace,[regex]::Escape('Button("Task Manager",OwnerShellOpen.OpenSystemTaskManager)'))).Count -ne 1 -or
 $workspace -match '(?i)Taskmgr\.exe'){
 throw 'R399_TASK_MANAGER_UI_BOUNDARY_DIVERGENCE'
}
$assembly=[Reflection.Assembly]::LoadFrom($app)
$type=$assembly.GetType('TaskbarMonitorEnhanced.OwnerShellOpen',$true)
$flags=[Reflection.BindingFlags]'Static,NonPublic'
$method=$type.GetMethod('ResolveOwnedDirectory',$flags)
$native=$type.GetMethod('ShellExecuteNative',$flags)
$manager=$type.GetMethod('OpenSystemTaskManager',[Reflection.BindingFlags]'Static,Public')
if(!$manager -or $manager.GetParameters().Count -ne 0 -or $manager.ReturnType -ne [void]){
 throw 'R399_SHARED_TASK_MANAGER_CONTRACT_MISSING'
}
'R399_PASS_BOTH_TASK_MANAGER_UI_ROUTES_USE_SHARED_OS_TARGET_NO_LAUNCH'
if(!$method -or !$native){throw 'R399_COMPILED_OWNER_SHELL_METHOD_MISSING'}
$attr=$native.GetCustomAttributes([Runtime.InteropServices.DllImportAttribute],$false)
if($attr.Count -ne 1 -or $attr[0].Value -ine 'shell32.dll' -or $attr[0].EntryPoint -cne 'ShellExecuteW'){
 throw 'R399_COMPILED_NATIVE_TARGET_MISMATCH'
}
'R399_PASS_NATIVE_SHELL_FILE_OBJECT_NULL_PARAMETERS'
$temp=Join-Path $env:TEMP ('tbme-r399-owner-folder-'+[Guid]::NewGuid().ToString('N'))
$owned=Join-Path $temp 'directory with spaces'
$logs=Join-Path $owned 'Logs'
function Resolve-Test([string]$candidate){
 try{
  $inputs=New-Object 'object[]' 2; $inputs[0]=$owned.PSObject.BaseObject; $inputs[1]=$candidate.PSObject.BaseObject; $v=$method.Invoke($null,$inputs)
  return [pscustomobject]@{Value=[string]$v;Error=''}
 }catch{
  return [pscustomobject]@{Value='';Error=$_.Exception.GetBaseException().GetType().Name}
 }
}
try{
 [void][IO.Directory]::CreateDirectory($logs)
 foreach($folder in @($owned,$logs)){
  $r=Resolve-Test $folder
  if($r.Error -or ![string]::Equals($r.Value,[IO.Path]::GetFullPath($folder),[StringComparison]::OrdinalIgnoreCase)){throw ('R399_OWNER_PATH_WITH_SPACES_NOT_PRESERVED error='+$r.Error+' actual='+$r.Value+' expected='+$folder)}
 }
 'R399_PASS_COMPILED_OWNER_FOLDERS_WITH_SPACES'
 $relative=Resolve-Test '.\directory with spaces'
 if($relative.Error -cne 'ArgumentException'){throw 'R399_RELATIVE_PATH_NOT_REJECTED'}
 'R399_PASS_RELATIVE_FOLDER_REJECTED'
 $quoted=Resolve-Test ('"'+$owned+'"')
 if($quoted.Error -notin @('ArgumentException','UnauthorizedAccessException')){throw ('R399_QUOTED_PATH_NOT_REJECTED_'+$quoted.Error)}
 'R399_PASS_QUOTE_INJECTION_REJECTED'
 [IO.Directory]::Delete($logs)
 $missing=Resolve-Test $logs
 if($missing.Error -cne 'DirectoryNotFoundException'){throw 'R399_MISSING_FOLDER_NOT_REJECTED'}
 'R399_PASS_MISSING_FOLDER_REJECTED'
 'R399_PASS_THREE_UI_FOLDER_CALLS_PINNED'
 'R399_PASS_NO_REAL_EXPLORER_LAUNCHED'
 'R399_RESULT=PASS_COMPILED_OWNER_SHELL_OBJECT_NO_COMMAND_LINE'
}finally{
 if([IO.Directory]::Exists($temp)){[IO.Directory]::Delete($temp,$true)}
}