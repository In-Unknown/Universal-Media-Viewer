param(
    [string]$InstallDirectory=(Join-Path $PSScriptRoot 'ffmpeg'),
    [string]$StatusPath='',
    [string]$PackagePath='',
    [string]$ReuseDirectory='',
    [string]$CancelFile='',
    [switch]$SetupOutput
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
function Setup-Line([string]$line) {
    if($SetupOutput){[Console]::WriteLine($line)}
}
function Check-Cancel {
    if($CancelFile -and [IO.File]::Exists($CancelFile)){throw [OperationCanceledException]::new('已取消准备媒体组件')}
}
function File-Digest($path) {
    $file=[IO.File]::OpenRead($path)
    try {
        $hash=[Security.Cryptography.SHA256]::Create()
        try {return [BitConverter]::ToString($hash.ComputeHash($file)).Replace('-','')}
        finally {$hash.Dispose()}
    } finally {$file.Dispose()}
}
function Verified-Binary($path,$entry) {
    return [IO.File]::Exists($path) -and (Get-Item -LiteralPath $path).Length -eq $entry.bytes -and
        (File-Digest $path) -eq $entry.sha256
}
function Verify-Archive($path) {
    Setup-Line 'S|正在校验压缩包 SHA-256'
    $bytes=(Get-Item -LiteralPath $path).Length
    if($bytes -ne $manifest.archiveBytes){throw "压缩包大小不符：收到 $bytes 字节，预期 $($manifest.archiveBytes) 字节"}
    $digest=File-Digest $path
    if($digest -ne $manifest.archiveSha256){throw "压缩包 SHA-256 不符：实际 $digest，预期 $($manifest.archiveSha256)"}
    Setup-Line "I|压缩包 SHA-256 校验通过：$digest"
}
function Response-Info($response) {
    # Signed redirect query strings are temporary credentials; log only the path.
    Setup-Line ("I|HTTP/{0} {1} {2}  ·  Content-Length: {3}" -f $response.ProtocolVersion,[int]$response.StatusCode,$response.StatusDescription,$response.ContentLength)
    Setup-Line ('I|响应地址：'+$response.ResponseUri.GetLeftPart([UriPartial]::Path))
}
function Receive-Package($source,$path,[bool]$hasAlternate) {
    $request=[Net.HttpWebRequest]::Create($source)
    $request.Timeout=15000;$request.ReadWriteTimeout=20000
    $request.UserAgent='UMV-Setup';$request.Accept='application/octet-stream'
    Setup-Line ('I|GET '+$request.RequestUri.GetLeftPart([UriPartial]::Path))
    try {$response=$request.GetResponse()}
    catch [Net.WebException] {
        if($_.Exception.Response){try{Response-Info $_.Exception.Response}finally{$_.Exception.Response.Close()}}
        throw
    }
    try {
        Response-Info $response
        if($response.ContentLength -ge 0 -and $response.ContentLength -ne $manifest.archiveBytes){
            throw "HTTP 响应大小不符：$($response.ContentLength) 字节，预期 $($manifest.archiveBytes) 字节"
        }
        $stream=$response.GetResponseStream()
        try {
            $output=[IO.File]::Create($path)
            try {
                $buffer=New-Object byte[] 262144
                $clock=[Diagnostics.Stopwatch]::StartNew();$last=-500;$count=0L
                while(($n=$stream.Read($buffer,0,$buffer.Length)) -gt 0){
                    Check-Cancel
                    $count+=$n;if($count -gt $manifest.archiveBytes){throw '响应超出锁定的压缩包大小'}
                    $output.Write($buffer,0,$n)
                    if($clock.ElapsedMilliseconds-$last -ge 350 -or $count -eq $manifest.archiveBytes){
                        $last=$clock.ElapsedMilliseconds;$rate=$count/[Math]::Max(.001,$clock.Elapsed.TotalSeconds)
                        $fraction=$count/[double]$manifest.archiveBytes
                        Setup-Line ('P|{0}|{1:P1}    {2:N1} / {3:N1} MiB    {4:N2} MiB/s' -f [int](1000*$fraction),$fraction,($count/1MB),($manifest.archiveBytes/1MB),($rate/1MB))
                        Publish 'downloading' $count
                        if($hasAlternate -and $last -ge 20000 -and $rate -lt 262144){throw '下载持续缓慢，正在尝试备用源'}
                    }
                }
            } finally {$output.Dispose()}
        } finally {$stream.Dispose()}
    } finally {$response.Dispose()}
}
function Ready {
    foreach($entry in $manifest.files){
        $path=Join-Path $destination ('bin/'+$entry.name)
        if(!(Verified-Binary $path $entry)){return $false}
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
    Setup-Line ('I|FFmpeg '+$manifest.version+'  ·  '+$manifest.archiveBytes+' 字节')
    if(Ready){Publish 'ready';exit 0}
    [IO.Directory]::CreateDirectory($destination) | Out-Null
    if(((Get-Item -LiteralPath $destination).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Linked dependency directory is not supported'}
    Publish 'waiting'
    $deadline=[DateTime]::UtcNow.AddMinutes(15)
    while(!$lock){
        Check-Cancel
        try {$lock=[IO.File]::Open((Join-Path $destination '.install.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
        catch [IO.IOException] {if([DateTime]::UtcNow -gt $deadline){throw 'Dependency installer lock timed out'};Start-Sleep -Milliseconds 500}
    }
    if(Ready){Publish 'ready';exit 0}
    Clear-Stage
    [IO.Directory]::CreateDirectory((Join-Path $stage 'bin')) | Out-Null
    $zip=Join-Path $stage 'package.zip'
    if($ReuseDirectory){
        Setup-Line 'S|正在校验已有安装的组件'
        # Copy first, then hash only the private snapshot passed to Setup.
        $reuse=$true
        foreach($entry in $manifest.files){
            Check-Cancel
            $source=Join-Path $ReuseDirectory ('bin/'+$entry.name)
            $copy=Join-Path $stage ('bin/'+$entry.name)
            if(![IO.File]::Exists($source) -or (Get-Item -LiteralPath $source).Length -ne $entry.bytes){$reuse=$false;break}
            try {
                [IO.File]::Copy($source,$copy,$true)
                if(!(Verified-Binary $copy $entry)){$reuse=$false;break}
            } catch [IO.IOException] {
                Setup-Line ('I|无法复用已有文件，将重新下载：'+$_.Exception.Message)
                $reuse=$false;break
            } catch [UnauthorizedAccessException] {
                Setup-Line ('I|无法读取已有文件，将重新下载：'+$_.Exception.Message)
                $reuse=$false;break
            }
        }
        if($reuse){
            Setup-Line 'I|已有组件 SHA-256 匹配，复用已验证的文件。'
            [IO.Directory]::CreateDirectory((Join-Path $destination 'bin')) | Out-Null
            foreach($entry in $manifest.files){Move-Item -LiteralPath (Join-Path $stage ('bin/'+$entry.name)) -Destination (Join-Path $destination ('bin/'+$entry.name)) -Force}
            Publish 'ready';exit 0
        }
    }
    if($PackagePath){
        Setup-Line 'S|正在读取离线压缩包'
        Copy-Item -LiteralPath $PackagePath -Destination $zip
        Verify-Archive $zip
    }else{
        [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
        $sources=@($manifest.url)
        if($manifest.apiAssetUrl){$sources+=($manifest.apiAssetUrl+'?download=1&t='+[DateTime]::UtcNow.Ticks)}
        $errors=@()
        for($i=0;$i -lt $sources.Count;$i++){
            Check-Cancel
            Setup-Line ("S|正在请求下载源 {0} / {1}" -f ($i+1),$sources.Count)
            Setup-Line 'P|0|正在建立连接…'
            Publish 'downloading'
            try {
                Receive-Package $sources[$i] $zip ($i+1 -lt $sources.Count)
                Check-Cancel
                Verify-Archive $zip
                break
            }catch [OperationCanceledException]{throw}
            catch {
                $ex=$_.Exception.GetBaseException()
                $detail="源 $($i+1) ($(([Uri]$sources[$i]).Host))：$($ex.Message)"
                $errors+=$detail;Setup-Line ("I|"+$detail)
                if($i+1 -eq $sources.Count){throw ($errors -join ' / ')}
            }
        }
    }
    Check-Cancel
    Setup-Line 'S|正在解压并逐个校验 ffmpeg 和 ffprobe'
    Publish 'verifying'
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
        if(!(Verified-Binary $file $entry)){throw "Executable verification failed: $($entry.name)"}
    }
    Publish 'installing'
    [IO.Directory]::CreateDirectory((Join-Path $destination 'bin')) | Out-Null
    foreach($entry in $manifest.files){
        $target=Join-Path $destination ('bin/'+$entry.name)
        # Keep a verified existing image, including one used by another player.
        if(Verified-Binary $target $entry){continue}
        Move-Item -LiteralPath (Join-Path $stage ('bin/'+$entry.name)) -Destination $target -Force
    }
    foreach($name in @('LICENSE','README.txt')){Move-Item -LiteralPath (Join-Path $stage $name) -Destination (Join-Path $destination $name) -Force}
    if(!(Ready)){throw 'Dependency installation incomplete'}
    Publish 'ready'
} catch {
    try {Publish 'error' 0 $_.Exception.Message} catch {}
    Setup-Line ('E|'+$_.Exception.Message)
    if(!$SetupOutput){Write-Error $_ -ErrorAction Continue}
    exit 1
} finally {
    if($archive){$archive.Dispose()}
    if($lock){try {Clear-Stage} finally {$lock.Dispose()}}
}
