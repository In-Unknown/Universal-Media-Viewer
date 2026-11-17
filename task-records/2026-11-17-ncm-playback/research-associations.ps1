param([string[]]$Repositories,[string[]]$Queries,[string[]]$Paths)
$ErrorActionPreference='Stop'
$out=Join-Path $PSScriptRoot 'research'
[IO.Directory]::CreateDirectory($out) | Out-Null
foreach($query in $Queries){
    try{
        $found=Invoke-RestMethod -Uri ('https://api.github.com/search/repositories?q='+[uri]::EscapeDataString($query)+'&sort=updated&per_page=12') -TimeoutSec 20
        $items=@($found.items | ForEach-Object {[pscustomobject]@{repo=$_.full_name;pushed=$_.pushed_at;stars=$_.stargazers_count}})
        [pscustomobject]@{query=$query;total=$found.total_count;items=$items} | ConvertTo-Json -Depth 5 -Compress
    }catch{Write-Output "$query : $($_.Exception.Message)"}
}
$Repositories | ForEach-Object -Parallel {
    $repo=$_
    try{
        $base='https://api.github.com/repos/'+$repo
        $info=Invoke-RestMethod -Uri $base -TimeoutSec 20
        $commits=Invoke-RestMethod -Uri ($base+'/commits?per_page=5') -TimeoutSec 20
        $files=Invoke-RestMethod -Uri ($base+'/contents') -TimeoutSec 20
        $readme=Invoke-RestMethod -Uri ($base+'/readme') -TimeoutSec 20
        $decoded=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($readme.content))
        $data=[ordered]@{repo=$repo;branch=$info.default_branch;pushed=$info.pushed_at;license=$info.license.spdx_id;commits=@($commits | ForEach-Object {[pscustomobject]@{sha=$_.sha;date=$_.commit.committer.date;message=$_.commit.message.Substring(0,[Math]::Min(400,$_.commit.message.Length))}});files=@($files | Select-Object name,path);readme=$decoded}
        $data | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $using:out ($repo.Replace('/','__')+'.json')) -Encoding utf8
        $data.readme=$decoded.Substring(0,[Math]::Min(5000,$decoded.Length))
        $data | ConvertTo-Json -Depth 8 -Compress
    }catch{Write-Output "$repo : $($_.Exception.Message)"}
} -ThrottleLimit 4
foreach($path in $Paths){
    try{
        $data=Invoke-RestMethod -Uri ('https://api.github.com/'+$path) -TimeoutSec 20
        $file=Join-Path $out (($path -replace '[^a-zA-Z0-9_.-]','_')+'.json')
        $data | ConvertTo-Json -Depth 25 | Set-Content -LiteralPath $file -Encoding utf8
        Write-Output "$path saved to $file"
    }catch{Write-Output "$path : $($_.Exception.Message)"}
}
