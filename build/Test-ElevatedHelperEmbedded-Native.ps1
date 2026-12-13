[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# GitHub-hosted Windows disposable reflection only: no UAC, PowerShell
# child, installed product, sensors, filesystem payload, or owner mutation.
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
if(-not [IO.File]::Exists($setup)) {throw 'TBME_EMBEDDED_HELPER_COMPILED_SETUP_MISSING'}
$assembly=[Reflection.Assembly]::LoadFile([IO.Path]::GetFullPath($setup))
$type=$assembly.GetType('SetupProgram',$true)
$flags=[Reflection.BindingFlags]'Static,NonPublic'
$method=$type.GetMethod('BuildElevatedSensorProcessInfo',$flags,$null,
  [Type[]]@([string],[string],[string],[string]),$null)
$resource=$type.GetMethod('Resource',$flags,$null,[Type[]]@([string]),$null)
if($null -eq $method -or $null -eq $resource) {
    throw 'TBME_EMBEDDED_HELPER_PRODUCTION_METHOD_MISSING'
}
$stream=[IO.Stream]$resource.Invoke($null,[object[]]@([string]'Payload.TBME_Setup_Elevated_Helper.ps1'))
if($null -eq $stream){throw 'TBME_EMBEDDED_HELPER_PE_RESOURCE_MISSING'}
try {
    $reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true)
    $original=$reader.ReadToEnd()
} finally {
    if($reader){$reader.Dispose()}
    else {$stream.Dispose()}
}
$cases=0
$marker='TBME_DO_NOT_EXECUTE_HOSTILE_SCRIPT_MARKER'
function CheckCase([string]$mode,[string]$payload,[string]$root,[string]$user) {
    $psi=[Diagnostics.ProcessStartInfo]$method.Invoke($null,
      [object[]]@($mode,$payload,$root,$user))
    $system=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    if($psi.FileName -cne $system -or $psi.WorkingDirectory -cne
        [IO.Path]::GetDirectoryName($system) -or
        $psi.Verb -cne 'runas' -or -not $psi.UseShellExecute) {
        throw 'TBME_EMBEDDED_HELPER_UAC_HOST_IDENTITY_FAILED'
    }
    $encodedPrefix='-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand '
    $fallbackPrefix='-NoProfile -NonInteractive -WindowStyle Hidden -Command "& { '
    $fallbackSuffix=' }"'
    if($psi.Arguments.Length -gt 31000 -or $psi.Arguments.Contains('-File ')) {
        throw 'TBME_EMBEDDED_HELPER_COMMAND_MODE_UNSAFE'
    }
    if($psi.Arguments.StartsWith($encodedPrefix,[StringComparison]::Ordinal)) {
        $encoded=$psi.Arguments.Substring($encodedPrefix.Length)
        $script=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($encoded))
        if($user.Length -ge 3000) {throw 'TBME_EMBEDDED_HELPER_MISSING_LONG_INPUT_FALLBACK'}
    }elseif($psi.Arguments.StartsWith($fallbackPrefix,[StringComparison]::Ordinal) -and
           $psi.Arguments.EndsWith($fallbackSuffix,[StringComparison]::Ordinal)) {
        $script=$psi.Arguments.Substring(
          $fallbackPrefix.Length,$psi.Arguments.Length-$fallbackPrefix.Length-$fallbackSuffix.Length)
        if($user.Length -lt 3000) {throw 'TBME_EMBEDDED_HELPER_PREMATURE_COMMAND_FALLBACK'}
        if($script.Contains('"')) {throw 'TBME_EMBEDDED_HELPER_UNTRUSTED_COMMAND_QUOTE'}
    }else {
        throw 'TBME_EMBEDDED_HELPER_UNSAFE_COMMAND_SWITCH'
    }
    $tokens=$null; $parseErrors=$null
    [void][Management.Automation.Language.Parser]::ParseInput(
      $script,[ref]$tokens,[ref]$parseErrors)
    if($parseErrors -and $parseErrors.Count -gt 0) {throw 'TBME_EMBEDDED_HELPER_BOOTSTRAP_PARSE_FAILED'}
    foreach($unsafe in @($marker,$payload,$root,$user)) {
        if($script.Contains($unsafe)) {throw 'TBME_EMBEDDED_HELPER_RAW_INPUT_IN_COMMAND'}
    }
    $match=[regex]::Match($script,
      "(?m)^\`$blob=\[Convert\]::FromBase64String\('(?<payload>[A-Za-z0-9+/=]+)'\)$")
    if(-not $match.Success) {throw 'TBME_EMBEDDED_HELPER_PE_GZIP_LITERAL_MISSING'}
    $zipBytes=[Convert]::FromBase64String($match.Groups['payload'].Value)
    $memory=[IO.MemoryStream]::new($zipBytes)
    $zip=[IO.Compression.GZipStream]::new($memory,[IO.Compression.CompressionMode]::Decompress)
    $reader=[IO.StreamReader]::new($zip,[Text.Encoding]::UTF8)
    try{$decoded=$reader.ReadToEnd()}finally{
      $reader.Dispose();$zip.Dispose();$memory.Dispose()
    }
    if($decoded -cne $original) {throw 'TBME_EMBEDDED_HELPER_PE_SOURCE_CHANGED'}
    foreach($pair in @(@('p',$payload),@('a',$root),@('u',$user))) {
        $match=[regex]::Match($script,
          "(?m)^\`$"+$pair[0]+"=d\('(?<data>[A-Za-z0-9+/=]+)'\)$")
        if(-not $match.Success -or
           [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(
                $match.Groups['data'].Value)) -cne $pair[1]) {
            throw 'TBME_EMBEDDED_HELPER_BASE64_TRANSPORT_BROKEN'
        }
    }
    $script:cases += 1
}
CheckCase 'Install' 'C:\test\payload' 'C:\test\root' 'OWNER_TEST'
CheckCase 'Uninstall' 'C:\x\y' 'C:\another' "evil' ; $marker ; '#"
CheckCase 'Install' 'C:\fixture' 'C:\root' ('A'*3000)
function Reject([string]$mode,[string]$payload,[string]$root,[string]$user) {
    $denied=$false
    try {
        [void]$method.Invoke($null,[object[]]@($mode,$payload,$root,$user))
    }catch {
        if($_.Exception.GetBaseException().Message -match 'mode|too long|missing|limit') {
            $denied=$true
        }else {throw}
    }
    if(-not $denied) {throw 'TBME_EMBEDDED_HELPER_UNSAFE_INPUT_ACCEPTED'}
    $script:cases += 1
}
Reject 'RunArbitraryCommand' 'C:\test' 'C:\root' 'owner'
Reject 'Install' 'C:\test' 'C:\root' ('A'*4097)
'TBME_EMBEDDED_ELEVATED_HELPER_DATA_ONLY_PASS Cases='+$cases+' NO_UAC_OR_OWNER_MUTATION'
