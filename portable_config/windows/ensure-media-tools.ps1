param(
    [string]$InstallDirectory=(Join-Path $PSScriptRoot 'ffmpeg'),
    [string]$StatusPath='',
    [string]$PackagePath=''
)
# Windows PowerShell 5.1 / .NET only. PackagePath is an optional offline ZIP;
# it must pass the same pinned hashes as a downloaded package.
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$manifest=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'media-tools.json') -Raw | ConvertFrom-Json
$destination=[IO.Path]::GetFullPath($InstallDirectory)
$lock=$null;$archive=$null;$stage=Join-Path $destination '.install-stage'
function Publish([string]$state,[long]$bytes=0,[string]$message=''){
    if(!$StatusPath){return}
    $pending=$StatusPath+'.pending'
    $data=@{state=$state;bytes=$bytes;total=$manifest.archiveBytes;message=$message;version=$manifest.version}
    [IO.File]::WriteAllText($pending,($data | ConvertTo-Json -Compress),[Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $pending -Destination $StatusPath -Force
}
function Ready {
    foreach($entry in $manifest.files){
        $path=Join-Path $destination ('bin/'+$entry.name)
        if(!(Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -ne $entry.bytes){return $false}
    }
    return $true
}
function Clear-Stage {
    # Never recursively remove a link, an arbitrary package path or install root.
    $full=[IO.Path]::GetFullPath($stage)
    if($full -ne [IO.Path]::Combine($destination,'.install-stage')){throw 'Unexpected staging directory'}
    if(Test-Path -LiteralPath $full){
        $items=@(Get-Item -LiteralPath $full)+@(Get-ChildItem -LiteralPath $full -Recurse -Force)
        if(@($items | Where-Object {($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0}).Count){throw 'Linked staging path is not supported'}
        Remove-Item -LiteralPath $full -Recurse -Force
    }
}
try {
    if(Ready){Publish 'ready';exit 0}
    [IO.Directory]::CreateDirectory($destination) | Out-Null
    if(((Get-Item -LiteralPath $destination).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Linked dependency directory is not supported'}
    Publish 'waiting'
    $deadline=[DateTime]::UtcNow.AddMinutes(15)
    while(!$lock){
        try {$lock=[IO.File]::Open((Join-Path $destination '.install.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
        catch [IO.IOException] {if([DateTime]::UtcNow -gt $deadline){throw 'Dependency installer lock timed out'};Start-Sleep -Milliseconds 500}
    }
    if(Ready){Publish 'ready';exit 0}
    Clear-Stage
    [IO.Directory]::CreateDirectory((Join-Path $stage 'bin')) | Out-Null
    $zip=Join-Path $stage 'package.zip'
    if($PackagePath){Copy-Item -LiteralPath $PackagePath -Destination $zip}
    else {
        Publish 'downloading'
        [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
        $request=[Net.HttpWebRequest]::Create($manifest.url)
        $request.Timeout=30000;$request.ReadWriteTimeout=30000;$request.UserAgent='mpv-viewer-dependencies/1'
        $response=$request.GetResponse()
        try {
            $inputStream=$response.GetResponseStream();$output=[IO.File]::Create($zip)
            try {
                $buffer=New-Object byte[] 1048576;$count=0L;$last=[DateTime]::MinValue
                while(($n=$inputStream.Read($buffer,0,$buffer.Length)) -gt 0){
                    $count+=$n;if($count -gt $manifest.archiveBytes){throw 'Package exceeds expected size'}
                    $output.Write($buffer,0,$n)
                    if(([DateTime]::UtcNow-$last).TotalMilliseconds -gt 500){Publish 'downloading' $count;$last=[DateTime]::UtcNow}
                }
            } finally {$output.Dispose();$inputStream.Dispose()}
        } finally {$response.Dispose()}
    }
    Publish 'verifying'
    if((Get-Item -LiteralPath $zip).Length -ne $manifest.archiveBytes -or (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $manifest.archiveSha256){throw 'Package size or SHA-256 mismatch'}
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive=[IO.Compression.ZipFile]::OpenRead($zip)
    # Extract exact files to fixed destinations; never trust archive paths.
    foreach($name in @('bin/ffmpeg.exe','bin/ffprobe.exe','LICENSE','README.txt')){
        $entry=$archive.GetEntry($manifest.archiveRoot+'/'+$name)
        if(!$entry){throw "Missing package member: $name"}
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,(Join-Path $stage $name),$false)
    }
    $archive.Dispose();$archive=$null
    foreach($entry in $manifest.files){
        $file=Join-Path $stage ('bin/'+$entry.name)
        if((Get-Item -LiteralPath $file).Length -ne $entry.bytes -or (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $entry.sha256){throw "Executable verification failed: $($entry.name)"}
    }
    Publish 'installing'
    [IO.Directory]::CreateDirectory((Join-Path $destination 'bin')) | Out-Null
    foreach($entry in $manifest.files){
        $target=Join-Path $destination ('bin/'+$entry.name)
        # Keep a verified existing image, including one used by another player.
        if((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $entry.sha256){continue}
        Move-Item -LiteralPath (Join-Path $stage ('bin/'+$entry.name)) -Destination $target -Force
    }
    foreach($name in @('LICENSE','README.txt')){Move-Item -LiteralPath (Join-Path $stage $name) -Destination (Join-Path $destination $name) -Force}
    if(!(Ready)){throw 'Dependency installation incomplete'}
    Publish 'ready'
} catch {
    try {Publish 'error' 0 $_.Exception.Message} catch {}
    Write-Error $_ -ErrorAction Continue
    exit 1
} finally {
    if($archive){$archive.Dispose()}
    if($lock){try {Clear-Stage} finally {$lock.Dispose()}}
}
