$ErrorActionPreference='Stop'
$compiler='C:/msys64/mingw64/bin/g++.exe'
$libs=@('-lOpenEXR','-lImath','-ltiff','-llcms2','-lws2_32','-lbcrypt','-lole32','-luuid','-lwindowscodecs','-lshell32','-lshlwapi')
$next=Join-Path $PSScriptRoot 'viewer-image-worker-next.exe'
$active=Join-Path $PSScriptRoot 'viewer-image-worker-v4.exe'
& $compiler -std=c++17 -O3 -municode -pthread -IC:/msys64/mingw64/include/OpenEXR -IC:/msys64/mingw64/include/Imath (Join-Path $PSScriptRoot 'viewer-large-image.cpp') -o $next @libs
if($LASTEXITCODE){throw 'Large image helper build failed'}
# Copy the dependency closure, not the developer toolchain's PATH.
$queue=[Collections.Generic.Queue[string]]::new()
$queue.Enqueue($next)
$seen=@{}
while($queue.Count){
    $binary=$queue.Dequeue()
    foreach($line in (& C:/msys64/mingw64/bin/objdump.exe -p $binary)){
        if($line -match 'DLL Name:\s+(\S+)'){
            $name=$Matches[1];$source=Join-Path 'C:/msys64/mingw64/bin' $name
            if(!$seen[$name] -and (Test-Path -LiteralPath $source)){
                $seen[$name]=$true
                $target=Join-Path $PSScriptRoot $name
                # Mapped dependencies cannot be overwritten. Identical runtime
                # files already deployed need no write while a player is open.
                if(!(Test-Path -LiteralPath $target) -or
                    (Get-FileHash -LiteralPath $source).Hash -ne (Get-FileHash -LiteralPath $target).Hash){
                    Copy-Item -LiteralPath $source -Destination $target
                }
                $queue.Enqueue($target)
            }
        }
    }
}
# Existing players keep their mapped executable; new players receive this build.
$old=Join-Path $PSScriptRoot ('viewer-image-worker-retired-'+[guid]::NewGuid().ToString('N')+'.exe')
if(Test-Path -LiteralPath $active){Move-Item -LiteralPath $active -Destination $old}
try {Move-Item -LiteralPath $next -Destination $active}
catch {if(Test-Path -LiteralPath $old){Move-Item -LiteralPath $old -Destination $active};throw}
Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'viewer-image-worker-retired-*.exe' | ForEach-Object {
    $retiredImage=$_
    try {Remove-Item -LiteralPath $retiredImage.FullName -ErrorAction Stop}
    catch {Write-Host ('In-use previous helper retained: '+$retiredImage.Name)}
}
$licenseRoot=Join-Path $PSScriptRoot 'large-image-licenses'
New-Item -ItemType Directory -Path $licenseRoot -Force | Out-Null
foreach($package in @('openexr','imath','libtiff','lcms2','gcc-libs','libwinpthread','winpthreads','libdeflate','jbigkit','libjpeg-turbo','lerc','libwebp','openjph','xz','zlib','zstd')){
    Copy-Item -LiteralPath (Join-Path 'C:/msys64/mingw64/share/licenses' $package) -Destination $licenseRoot -Recurse -Force
}
$files=@('viewer-image-worker-v4.exe')+@($seen.Keys | Sort-Object)
$manifest=[ordered]@{
    source='https://packages.msys2.org/base/mingw-w64-openexr'
    build='build-large-image.ps1; MSYS2 mingw64 OpenEXR, libtiff, lcms2'
    files=@($files | ForEach-Object {
        $item=Get-Item -LiteralPath (Join-Path $PSScriptRoot $_)
        [ordered]@{name=$_;bytes=$item.Length;sha256=(Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash.ToLowerInvariant()}
    })
}
$manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'large-image-runtime.json') -Encoding utf8
