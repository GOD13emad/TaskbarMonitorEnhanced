[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$SupervisorExecutable,
    [Parameter(Mandatory=$true)][string]$BrokerExecutable
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -ne 'Desktop'){throw 'NET48_DESKTOP_REQUIRED'}
$supervisorPath=(Resolve-Path -LiteralPath $SupervisorExecutable).Path
$brokerPath=(Resolve-Path -LiteralPath $BrokerExecutable).Path
if(![string]::Equals([IO.Path]::GetDirectoryName($supervisorPath),[IO.Path]::GetDirectoryName($brokerPath),[StringComparison]::OrdinalIgnoreCase)){
    throw 'SUPERVISOR_BROKER_PACKAGE_LAYOUT_MISMATCH'
}
$lhmPath=Join-Path $PSScriptRoot '_deps\LHM\LibreHardwareMonitorLib.dll'
if(Test-Path -LiteralPath $lhmPath){[Reflection.Assembly]::LoadFrom($lhmPath)|Out-Null}
$supervisorAssembly=[Reflection.Assembly]::LoadFrom($supervisorPath)
$brokerAssembly=[Reflection.Assembly]::LoadFrom($brokerPath)
$supervisorType=$supervisorAssembly.GetType('TaskbarMonitorSensorSupervisor',$true)
$brokerType=$brokerAssembly.GetType('TaskbarMonitorSensorBroker.Program',$true)
$flags=[Reflection.BindingFlags]'Static,NonPublic'
$parseActual=$supervisorType.GetMethod('ParseArgs',$flags)
$parseSupervisor=$supervisorType.GetMethod('ParseArgsForRoots',$flags)
$buildSupervisor=$supervisorType.GetMethod('BuildBrokerStartInfo',$flags)
$leaseType=$supervisorAssembly.GetType('TaskbarMonitorSensorSupervisor+BrokerLaunchLease',$true)
$acquireLease=$leaseType.GetMethod('Acquire',$flags)
$parseBroker=$brokerType.GetMethod('TryParseLaunch',$flags)
if(!$acquireLease){throw 'LAUNCH_LEASE_CONTRACT_MISSING'}
if(!$parseActual -or !$parseSupervisor -or !$buildSupervisor -or !$parseBroker){throw 'LAUNCH_CONTRACT_MISSING'}

function Parse-Supervisor {
    param([AllowNull()][AllowEmptyCollection()][string[]]$Vector)
    $p=New-Object 'object[]' 5
    $p[0]=$Vector
    $p[1]=$protectedDir.PSObject.BaseObject
    $p[2]=$programFiles.PSObject.BaseObject
    $p[3]=$profile.PSObject.BaseObject
    $p[4]=$localData.PSObject.BaseObject
    return [bool]$parseSupervisor.Invoke($null,$p)
}
function Build-Supervisor([string]$mode,$Lease=$null){
    $p=New-Object 'object[]' 2
    $p[0]=$Lease
    $p[1]=$mode
    return $buildSupervisor.Invoke($null,$p)
}
function Acquire-LaunchLease([string]$mode,[string]$output){
    return $acquireLease.Invoke($null,[object[]]@($brokerPath.PSObject.BaseObject,
        $mode.PSObject.BaseObject,$output.PSObject.BaseObject,$programFiles.PSObject.BaseObject,
        $profile.PSObject.BaseObject,$localData.PSObject.BaseObject))
}
function Parse-Broker {
    param([AllowNull()][AllowEmptyCollection()][string[]]$Vector)
    $p=New-Object 'object[]' 3
    $p[0]=$Vector
    $p[1]=$null
    $p[2]=$null
    $accepted=[bool]$parseBroker.Invoke($null,$p)
    return [pscustomobject]@{Accepted=$accepted;Mode=[string]$p[1];OutputLeaf=[string]$p[2]}
}
function Expect-BuildRejected([string]$mode,$Lease=$null){
    $rejected=$false
    try{$null=Build-Supervisor $mode $Lease}
    catch {
        $cause=$_.Exception
        while($cause.InnerException){$cause=$cause.InnerException}
        if($cause -is [ArgumentException] -or $cause -is [InvalidOperationException]){$rejected=$true}
        else{throw}
    }
    if(!$rejected){throw 'UNADMITTED_LAUNCH_SPEC_ACCEPTED'}
}
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class TbmeArgvFixture
{
    [DllImport("shell32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern IntPtr CommandLineToArgvW(string commandLine,out int argc);
    [DllImport("kernel32.dll")]
    static extern IntPtr LocalFree(IntPtr hMem);
    public static string[] Parse(string line)
    {
        int count;
        IntPtr p=CommandLineToArgvW(line,out count);
        if(p==IntPtr.Zero)throw new InvalidOperationException("argv parser failed");
        try {
            string[] result=new string[count];
            for(int i=0;i<count;i++)
                result[i]=Marshal.PtrToStringUni(Marshal.ReadIntPtr(p,i*IntPtr.Size));
            return result;
        } finally { LocalFree(p); }
    }
}
'@
# Exercise the same private admission function against an isolated synthetic
# ProgramFiles and profile tree. No actual product installation is touched.
$fixtureRoot=Join-Path ([IO.Path]::GetFullPath($env:TEMP)) ('tbme-launch-contract-'+[Guid]::NewGuid().ToString('N'))
if([IO.Directory]::Exists($fixtureRoot)){throw 'LAUNCH_FIXTURE_COLLISION'}
$programFiles=Join-Path $fixtureRoot 'Program Files'
$profile=Join-Path $fixtureRoot 'Profile With Spaces'
$localData=Join-Path $profile 'AppData\Local'
$protectedDir=Join-Path $programFiles 'TaskbarMonitorEnhanced\SensorBroker'
$packageBroker=$brokerPath
$brokerPath=Join-Path $protectedDir 'TaskbarMonitorSensorBroker.exe'
try {
[void][IO.Directory]::CreateDirectory($protectedDir)
[void][IO.Directory]::CreateDirectory((Join-Path $localData 'TaskbarMonitorEnhanced'))
[IO.File]::Copy($packageBroker,$brokerPath,$false)
# The real entry point must refuse a package outside the protected directory.
$actual=New-Object 'object[]' 1
$actual[0]=[string[]]@()
if([bool]$parseActual.Invoke($null,$actual)){throw 'PACKAGE_LOCAL_ENTRYPOINT_ADMITTED'}
$outputRoot=[IO.Path]::GetFullPath((Join-Path $localData 'TaskbarMonitorEnhanced'))
$expectedCpu=Join-Path $outputRoot 'cpu_temp_broker.json'
$expectedGpu=Join-Path $outputRoot 'gpu_temp_broker.json'
$expectedStorage=Join-Path $outputRoot 'storage_temp_broker.json'
$brokerField=$supervisorType.GetField('BrokerPath',$flags)
$cpuField=$supervisorType.GetField('CpuOutput',$flags)
$gpuField=$supervisorType.GetField('GpuOutput',$flags)
$storageField=$supervisorType.GetField('StorageOutput',$flags)
if(!$brokerField -or !$cpuField -or !$gpuField -or !$storageField){throw 'SUPERVISOR_PATH_FIELDS_MISSING'}
$cases=1


$supervisorFixtures=@(
    [pscustomobject]@{Vector=[string[]]@()},
    [pscustomobject]@{Vector=[string[]]@('--broker',$brokerPath,'--output',$expectedCpu)},
    [pscustomobject]@{Vector=[string[]]@('--output',$expectedCpu,'--broker',$brokerPath)},
    [pscustomobject]@{Vector=[string[]]@('--broker',(Join-Path $env:WINDIR 'System32\cmd.exe'),'--output',(Join-Path $env:WINDIR 'win.ini'))}
)
foreach($fixture in $supervisorFixtures){
    if(!(Parse-Supervisor -Vector $fixture.Vector)){throw 'SUPERVISOR_INSTALLED_OR_LEGACY_CONTRACT_REJECTED'}
    if(![string]::Equals([string]$brokerField.GetValue($null),$brokerPath,[StringComparison]::OrdinalIgnoreCase)){throw ('SUPERVISOR_BROKER_PATH_NOT_PROTECTED_CANONICAL actual='+[string]$brokerField.GetValue($null)+' expected='+$brokerPath)}
    foreach($pair in @(
        @{field=$cpuField;expected=$expectedCpu},
        @{field=$gpuField;expected=$expectedGpu},
        @{field=$storageField;expected=$expectedStorage}
    )){
        if(![string]::Equals([string]$pair.field.GetValue($null),[string]$pair.expected,[StringComparison]::OrdinalIgnoreCase)){throw 'SUPERVISOR_OUTPUT_PATH_NOT_FIXED_KNOWN_FOLDER'}
    }
    $cases++
    # No lease means no launch metadata. Acquire real native handles only
    # in the disposable fixture; never start a packaged Broker.
    foreach($mode in @('--run-cpu','--run-gpu','--once-storage')){
        Expect-BuildRejected $mode
        $cases++
        $output=switch($mode){'--run-cpu'{$expectedCpu};'--run-gpu'{$expectedGpu};default{$expectedStorage}}
        $lease=Acquire-LaunchLease $mode $output
        try{
            $psi=Build-Supervisor $mode $lease
            if(![string]::Equals($psi.FileName,$brokerPath,[StringComparison]::OrdinalIgnoreCase) -or
               ![string]::Equals($psi.WorkingDirectory,$protectedDir,[StringComparison]::OrdinalIgnoreCase) -or
               $psi.Arguments -cne $mode -or $psi.UseShellExecute -or !$psi.CreateNoWindow){
                throw 'UNEXPECTED_PINNED_PROCESS_SPEC'
            }
            $parsed=[TbmeArgvFixture]::Parse('fixture.exe '+$psi.Arguments)
            if($parsed.Length -ne 2 -or $parsed[1] -cne $mode){throw 'PATH_OR_EXTRA_ARG_CROSSED_PROCESS_BOUNDARY'}
            $cases++
            $wrongMode=if($mode -ceq '--run-cpu'){'--run-gpu'}else{'--run-cpu'}
            Expect-BuildRejected $wrongMode $lease
            $cases++
            $foreign=Join-Path $env:WINDIR 'System32\cmd.exe'
            $brokerField.SetValue($null,$foreign.PSObject.BaseObject)
            try{Expect-BuildRejected $mode $lease;$cases++}
            finally{$brokerField.SetValue($null,$brokerPath.PSObject.BaseObject)}
        }finally{$lease.Dispose()}
        Expect-BuildRejected $mode $lease
        $cases++
    }
}
$supervisorNegative=@(
    [pscustomobject]@{Vector=[string[]]@()},
    [pscustomobject]@{Vector=[string[]]@('--broker')},
    [pscustomobject]@{Vector=[string[]]@('--broker',$brokerPath)},
    [pscustomobject]@{Vector=[string[]]@('--broker',$brokerPath,'--broker',$brokerPath)},
    [pscustomobject]@{Vector=[string[]]@('--unknown','value','--output',$expectedCpu)},
    [pscustomobject]@{Vector=[string[]]@('--broker','','--output',$expectedCpu)},
    [pscustomobject]@{Vector=[string[]]@('--output',$expectedCpu,'--broker','')},
    [pscustomobject]@{Vector=[string[]]@('--broker',$brokerPath,'--output',$expectedCpu,'--extra','value')},
    [pscustomobject]@{Vector=[string[]]@('--output',$expectedCpu)}
)
foreach($fixture in $supervisorNegative){
    if($fixture.Vector.Length -eq 0){continue}
    if(Parse-Supervisor -Vector $fixture.Vector){throw 'UNEXPECTED_SUPERVISOR_ARGUMENT_ADMITTED'}
    if($brokerField.GetValue($null) -or $cpuField.GetValue($null) -or $gpuField.GetValue($null) -or $storageField.GetValue($null)){
        throw 'SUPERVISOR_REJECTION_DID_NOT_CLEAR_LAUNCH_STATE'
    }
    Expect-BuildRejected '--run-cpu'
    $cases++
}

$brokerPositive=@(
    @{vector=[string[]]@('--run-cpu');mode='--run-cpu';leaf='cpu_temp_broker.json'},
    @{vector=[string[]]@('--run');mode='--run-cpu';leaf='cpu_temp_broker.json'},
    @{vector=[string[]]@('--run-gpu');mode='--run-gpu';leaf='gpu_temp_broker.json'},
    @{vector=[string[]]@('--once');mode='--once-cpu';leaf='cpu_temp_broker.json'},
    @{vector=[string[]]@('--once-cpu');mode='--once-cpu';leaf='cpu_temp_broker.json'},
    @{vector=[string[]]@('--once-gpu');mode='--once-gpu';leaf='gpu_temp_broker.json'},
    @{vector=[string[]]@('--once-storage');mode='--once-storage';leaf='storage_temp_broker.json'}
)
foreach($fixture in $brokerPositive){
    $result=Parse-Broker -Vector $fixture.vector
    if(!$result.Accepted -or $result.Mode -cne $fixture.mode -or $result.OutputLeaf -cne $fixture.leaf){
        throw 'BROKER_FIXED_MODE_OR_OUTPUT_MAPPING_FAILED'
    }
    $cases++
}
$brokerNegative=@(
    [pscustomobject]@{Vector=[string[]]@()},
    [pscustomobject]@{Vector=[string[]]@('--run-cpu',$expectedCpu)},
    [pscustomobject]@{Vector=[string[]]@('--run-gpu',$expectedGpu)},
    [pscustomobject]@{Vector=[string[]]@('--once-storage',$expectedStorage)},
    [pscustomobject]@{Vector=[string[]]@('--run-cpu','C:\Windows\System32\cmd.exe')},
    [pscustomobject]@{Vector=[string[]]@('--unknown')},
    [pscustomobject]@{Vector=[string[]]@('')},
    [pscustomobject]@{Vector=[string[]]@('--once-storage','"C:\Windows\win.ini"')},
    [pscustomobject]@{Vector=[string[]]@('--run-cpu','..\win.ini')}
)
foreach($fixture in $brokerNegative){
    $result=Parse-Broker -Vector $fixture.Vector
    if($result.Accepted -or $result.Mode -or $result.OutputLeaf){throw 'UNEXPECTED_BROKER_ARGUMENT_ADMITTED'}
    $cases++
}
Expect-BuildRejected '--unsupported-mode'
if(!(Parse-Supervisor -Vector ([string[]]@()))){throw 'VALID_FIXTURE_REBIND_FAILED'}
$lease=Acquire-LaunchLease '--run-cpu' $expectedCpu
try{Expect-BuildRejected '--unsupported-mode' $lease;$cases++}finally{$lease.Dispose()}
$cases++
# Refuse a noncanonical executable directory using the same production method.
$invalid=New-Object 'object[]' 5
$invalid[0]=[string[]]@()
$invalid[1]=([IO.Path]::GetDirectoryName($packageBroker))
$invalid[2]=$programFiles.PSObject.BaseObject
$invalid[3]=$profile.PSObject.BaseObject
$invalid[4]=$localData.PSObject.BaseObject
if([bool]$parseSupervisor.Invoke($null,$invalid)){throw 'WRONG_EXECUTABLE_DIRECTORY_ADMITTED'}
Expect-BuildRejected '--run-cpu'
$cases++
"TBME_SENSOR_LAUNCH_CONTRACT_PASS Cases=$cases"
} finally {
    if([IO.Directory]::Exists($fixtureRoot)){[IO.Directory]::Delete($fixtureRoot,$true)}
}
