# Loaded only for online installs. Each HTTP worker owns one private partial file.
function Read-DownloadSource {
    param($state, $url, $path, [long]$size, $events)
    $ErrorActionPreference = 'Stop'
    $request = [Net.HttpWebRequest]::Create($url)
    $request.Timeout = 30000
    $request.ReadWriteTimeout = 30000
    $request.UserAgent = 'UMV-Setup'
    $request.Accept = 'application/octet-stream'
    $state.Request = $request
    $offset = $state.Bytes
    $response = $null
    $output = $null
    try {
        if ($state.Stopping) { return }
        if ($offset) { $request.AddRange([long]$offset) }
        $response = $request.GetResponse()
        $status = [int]$response.StatusCode
        $events.Enqueue(("HTTP/{0} {1} · {2} · Content-Length: {3}" -f $response.ProtocolVersion,
            $status, $response.ResponseUri.GetLeftPart([UriPartial]::Path), $response.ContentLength))
        if ($status -eq 206) {
            $expected = "bytes {0}-{1}/{2}" -f $offset, ($size - 1), $size
            if ($response.Headers['Content-Range'] -ne $expected) { throw '服务器返回了错误的续传区间' }
        } elseif ($status -eq 200) {
            if ($offset) { $events.Enqueue('服务器不支持断点续传，从头接收此源') }
            $offset = 0L
        } else { throw "HTTP $status" }
        if ($response.ContentLength -ge 0 -and $response.ContentLength -ne ($size - $offset)) {
            throw '响应大小与锁定的压缩包不符'
        }
        $output = [IO.File]::Open($path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::Read)
        $output.SetLength($offset)
        $output.Position = $offset
        $state.Bytes = $offset
        $stream = $response.GetResponseStream()
        $buffer = New-Object byte[] 131072
        while (!$state.Stopping -and ($n = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            if ($output.Position + $n -gt $size) { throw '响应超过锁定的压缩包大小' }
            $output.Write($buffer, 0, $n)
            $state.Bytes = $output.Position
            $state.Received += $n
        }
        if (!$state.Stopping -and $state.Bytes -ne $size) { throw '连接在下载完成前结束' }
    } catch {
        if (!$state.Stopping) { $state.Failure = $_.Exception.GetBaseException().Message }
    } finally {
        if ($output) { $output.Dispose() }
        if ($response) { $response.Dispose() }
    }
}

function Start-DownloadSource($source) {
    if ($source.Job -or $source.State.Failure -or $source.State.Bytes -eq $manifest.archiveBytes) { return }
    $source.State.Stopping = $false
    $source.State.Request = $null
    $source.Pipe = [PowerShell]::Create()
    $null = $source.Pipe.AddScript(${function:Read-DownloadSource}.ToString()).AddArgument($source.State).
        AddArgument($source.Url).AddArgument($source.Path).AddArgument([long]$manifest.archiveBytes).AddArgument($source.Events)
    Setup-Line ('I|GET ' + ([uri]$source.Url).GetLeftPart([UriPartial]::Path) + ' · 起始字节 ' + $source.State.Bytes)
    $source.Job = $source.Pipe.BeginInvoke()
}

function Stop-DownloadSource($source) {
    if (!$source.Pipe) { return }
    try {
        if ($source.Job) {
            if (!$source.Job.IsCompleted) {
                $source.State.Stopping = $true
                if ($source.State.Request) { $source.State.Request.Abort() }
            }
            $null = $source.Pipe.EndInvoke($source.Job)
            if ($source.Pipe.HadErrors -and !$source.State.Failure) {
                $source.State.Failure = $source.Pipe.Streams.Error[0].Exception.Message
            }
        }
    } finally {
        $source.Pipe.Dispose()
        $source.Pipe = $null
        $source.Job = $null
    }
}

function Measure-DownloadSources($group, [double]$seconds, [string]$phase) {
    Setup-Line ("S|" + $phase)
    foreach ($source in $group) {
        $source.StartBytes = $source.State.Received
        Start-DownloadSource $source
    }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        Check-Cancel
        $active = 0
        $bestBytes = 0L
        $sumRate = 0.0
        foreach ($source in $group) {
            $line = ''
            while ($source.Events.TryDequeue([ref]$line)) { Setup-Line ("I|{0} · {1}" -f $source.Name, $line) }
            if ($source.Job -and $source.Job.IsCompleted) { Stop-DownloadSource $source }
            if ($source.State.Failure) {
                if (!$source.Reported) {
                    Setup-Line ("I|{0} · {1}" -f $source.Name, $source.State.Failure)
                    $source.Reported = $true
                }
                continue
            }
            $source.Rate = ($source.State.Received - $source.StartBytes) / [Math]::Max(.001, $watch.Elapsed.TotalSeconds)
            if (!$source.Job -and $source.State.Bytes -eq $manifest.archiveBytes) {
                try { Verify-Archive $source.Path }
                catch {
                    $source.State.Failure = $_.Exception.Message
                    Setup-Line ("I|淘汰 {0} · {1}" -f $source.Name, $source.State.Failure)
                    continue
                }
                Setup-Line ('P|1000|100% · ' + $source.Name)
                Setup-Line ('I|已完成并校验：' + $source.Name)
                return $source
            }
            if ($source.Job) { $active++ }
            $sumRate += $source.Rate
            $bestBytes = [Math]::Max($bestBytes, [long]$source.State.Bytes)
        }
        if (!$active) { return }
        $fraction = $bestBytes / [double]$manifest.archiveBytes
        Setup-Line ('P|{0}|{1:P1} · {2:N1} / {3:N1} MiB · {4:N2} MiB/s · {5:N0} 秒' -f
            [int](1000*$fraction), $fraction, ($bestBytes/1MB), ($manifest.archiveBytes/1MB), ($sumRate/1MB), $watch.Elapsed.TotalSeconds)
        Publish 'downloading' $bestBytes $phase
        if ($watch.Elapsed.TotalSeconds -ge $seconds) { break }
        Start-Sleep -Milliseconds 350
    } while ($true)
}

function Select-DownloadCandidates($group) {
    foreach ($source in $group) {
        if ($source.State.Failure) { continue }
        $eta = [double]::PositiveInfinity
        if ($source.Rate -gt 0) { $eta = ($manifest.archiveBytes - $source.State.Bytes) / $source.Rate }
        $detail = '{0} · {1:N2} MiB/s · 预计剩余 {2:N0} 秒' -f $source.Name, ($source.Rate/1MB), $eta
        if ($eta -gt 300) { Setup-Line ('I|淘汰慢源：' + $detail) }
        else { Setup-Line ('I|可用：' + $detail); $source }
    }
}

function Receive-MediaPackage($urls, $zip) {
    $parallelSeconds = 30
    $soloSeconds = 5
    [Net.ServicePointManager]::DefaultConnectionLimit = [Math]::Max([Net.ServicePointManager]::DefaultConnectionLimit, $urls.Count)
    $sources = @(foreach ($url in $urls) {
        [pscustomobject]@{
            Url = $url; Name = ([uri]$url).Authority
            Path = Join-Path $stage ([Guid]::NewGuid().ToString('N') + '.part')
            State = [hashtable]::Synchronized(@{ Bytes=0L; Received=0L; Stopping=$false; Request=$null; Failure='' })
            Events = [Collections.Concurrent.ConcurrentQueue[string]]::new()
            Pipe=$null; Job=$null; StartBytes=0L; Rate=0.0; Reported=$false
        }
    })
    try {
        $winner = Measure-DownloadSources $sources $parallelSeconds "正在并行测速（$($sources.Count) 个源，30 秒）"
        if (!$winner) {
            $live = @($sources | Where-Object { !$_.State.Failure } | Sort-Object Rate -Descending)
            if (!$live.Count) { throw '所有下载源均失败，请查看各源的 HTTP 详情后重试。' }
            $leader = $live[0]
            foreach ($source in $live | Select-Object -Skip 1) { Stop-DownloadSource $source }
            # A peer may have finished between the last poll and stopping its request.
            foreach ($peer in $live | Select-Object -Skip 1) {
                if (!$peer.State.Failure -and $peer.State.Bytes -eq $manifest.archiveBytes) {
                    $winner = Measure-DownloadSources @($peer) 0 ('正在检查已下载的包：' + $peer.Name)
                    if ($winner) { break }
                }
            }
            if (!$winner -and $live.Count -gt 1) {
                # Compare the same connection before/after freeing the other streams.
                $parallelRate = $leader.Rate
                $winner = Measure-DownloadSources @($leader) $soloSeconds ("正在独占测速（5 秒）并检查带宽争用：" + $leader.Name)
                $parallelQualifies = @($live | Where-Object {
                    $rate = if ($_ -eq $leader) { $parallelRate } else { $_.Rate }
                    $rate * 300 -ge $manifest.archiveBytes - $_.State.Bytes
                }).Count -gt 0
                if (!$winner -and ($leader.Rate -gt 1.25 * $parallelRate -or !$parallelQualifies)) {
                    Setup-Line 'I|并行测速受带宽限制或没有合格线路，改为逐源独占测速。'
                    Stop-DownloadSource $leader
                    foreach ($source in $live | Select-Object -Skip 1) {
                        $winner = Measure-DownloadSources @($source) $soloSeconds ("正在独占测速（5 秒）：" + $source.Name)
                        if ($winner) { break }
                        Stop-DownloadSource $source
                    }
                } else {
                    $leader.Rate = $parallelRate
                }
            }
            if (!$winner) {
                $ranked = @(Select-DownloadCandidates $live | Sort-Object Rate -Descending)
                foreach ($source in $live) {
                    if (!$ranked.Count -or $source -ne $ranked[0]) { Stop-DownloadSource $source }
                }
                if (!$ranked.Count) { throw '没有下载源预计能在 5 分钟内完成，请查看测速详情后重试。' }
                foreach ($source in $ranked) {
                    $winner = Measure-DownloadSources @($source) ([double]::PositiveInfinity) ("正在从最快可用源继续下载：" + $source.Name)
                    if ($winner) { break }
                }
            }
        }
        if (!$winner) { throw '候选源下载或校验失败，请查看详情后重试。' }
        Check-Cancel
        [IO.File]::Move($winner.Path, $zip)
    } finally {
        foreach ($source in $sources) { Stop-DownloadSource $source }
        foreach ($source in $sources) { [IO.File]::Delete($source.Path) }
    }
}
