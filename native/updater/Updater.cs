// UMV updater: anonymous release checks and a temporary, independent update worker.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace Umv.Update {
public static class Updater {
    public const string Repository = "In-Unknown/Universal-Media-Viewer";
    public const string ApiUrl = "https://api.github.com/repos/" + Repository + "/releases/latest";
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
    static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);
    public static Action<string,int> Progress = delegate {};
    public static Dictionary<string,object> Object(string text) { return Json.Deserialize<Dictionary<string,object>>(text); }
    public static string Text(IDictionary<string,object> d, string key) { return d.ContainsKey(key) && d[key] != null ? Convert.ToString(d[key]) : ""; }
    static void Save(string file, object value) { File.WriteAllText(file, Json.Serialize(value), Utf8); }
    public static string Full(string path) { return Path.GetFullPath(path).TrimEnd(Path.DirectorySeparatorChar); }
    public static bool Below(string file, string root) { return Full(file).StartsWith(Full(root) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase); }
    public static void NoLinks(string path) {
        for (string p = Full(path); !String.IsNullOrEmpty(p); p = Path.GetDirectoryName(p))
            if ((Directory.Exists(p) || File.Exists(p)) && (File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("更新目录不能包含符号链接或目录联接。");
    }
    public static void SafeRoot(string path) {
        string root = Full(path);
        if (root.Length <= 3 || Path.GetDirectoryName(root) == Path.GetPathRoot(root) ||
            new[] { Environment.GetFolderPath(Environment.SpecialFolder.Windows), Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                    Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), Path.GetTempPath() }
                .Any(p => !String.IsNullOrEmpty(p) && String.Equals(root, Full(p), StringComparison.OrdinalIgnoreCase)))
            throw new IOException("拒绝将系统目录或父目录作为 UMV 安装目录。");
        NoLinks(root);
    }
    public static Dictionary<string,object> ReadInstall(string root) {
        SafeRoot(root);
        var m = Object(File.ReadAllText(Path.Combine(root,"RELEASE-MANIFEST.json"), Utf8));
        var files = m.ContainsKey("files") ? m["files"] as Dictionary<string,object> : null;
        if (files == null || !files.ContainsKey("umv.exe") || !File.Exists(Path.Combine(root,"umv.exe")))
            throw new IOException("该目录不是完整的 UMV 安装。");
        ParseVersion(Text(m,"version"));
        return m;
    }
    static Tuple<Version,int,string> ParseVersion(string version) {
        var m = Regex.Match(version, @"^v?(\d+)\.(\d+)\.(\d+)(?:(beta|alpha|gamma)|-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$");
        if (!m.Success) throw new InvalidDataException("无法识别版本号：" + version);
        string pre = m.Groups[4].Value + m.Groups[5].Value;
        int rank = pre == "" ? 4 : pre == "beta" ? 1 : pre == "alpha" ? 2 : pre == "gamma" ? 3 : 0;
        return Tuple.Create(new Version(Int32.Parse(m.Groups[1].Value), Int32.Parse(m.Groups[2].Value), Int32.Parse(m.Groups[3].Value)),rank,pre);
    }
    public static int Compare(string left,string right) {
        var a=ParseVersion(left);var b=ParseVersion(right);
        int n=a.Item1.CompareTo(b.Item1);if(n!=0)return n;
        n=a.Item2.CompareTo(b.Item2);return n!=0?n:StringComparer.Ordinal.Compare(a.Item3,b.Item3);
    }
    public static string Kind(string root) {
        string marker=Path.Combine(root,"INSTALLATION.json");
        if(File.Exists(marker)) {
            string kind=Text(Object(File.ReadAllText(marker,Utf8)),"kind");
            if(kind=="installer" || kind=="portable") return kind;
            throw new InvalidDataException("无法识别发行类型。");
        }
        return File.Exists(Path.Combine(root,"unins000.exe"))?"installer":"portable";
    }
    public static string UpdateRoot(string root,string version) {
        root=Full(root);SafeRoot(root);ParseVersion(version);
        string name=Path.GetFileName(root);
        if(!Regex.IsMatch(name,@"^umv-v?\d+\.\d+\.\d+(?:(?:beta|alpha|gamma)|-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$",RegexOptions.IgnoreCase))return root;
        string target=Path.Combine(Path.GetDirectoryName(root),name.Substring(0,4)+version.TrimStart('v'));
        SafeRoot(target);return target;
    }
    static void CheckTarget(string root,string target) {
        SafeRoot(target);
        if(!String.Equals(root,target,StringComparison.OrdinalIgnoreCase) && (Directory.Exists(target) || File.Exists(target)))
            throw new IOException("新版目标目录已存在，原安装保持不变："+target);
    }
    static object Com(object value,string member,System.Reflection.BindingFlags flags,params object[] args) {
        return value.GetType().InvokeMember(member,flags,null,value,args);
    }
    static string ShortcutValue(object shortcut,string name) {
        return Convert.ToString(Com(shortcut,name,System.Reflection.BindingFlags.GetProperty));
    }
    static object OpenShortcut(object shell,string file) {
        return Com(shell,"CreateShortcut",System.Reflection.BindingFlags.InvokeMethod,file);
    }
    static bool OwnedPath(string value,string root) {
        return !String.IsNullOrEmpty(value) && (String.Equals(value,root,StringComparison.OrdinalIgnoreCase) ||
            value.StartsWith(root+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase));
    }
    static void FindShortcuts(object shell,string folder,string root,List<string> found) {
        if(!Directory.Exists(folder) || (File.GetAttributes(folder)&FileAttributes.ReparsePoint)!=0)return;
        try {
            foreach(string file in Directory.GetFiles(folder,"*.lnk")) {
                object shortcut=null;
                try {
                    if((File.GetAttributes(file)&FileAttributes.ReparsePoint)!=0)continue;
                    shortcut=OpenShortcut(shell,file);
                    if(OwnedPath(ShortcutValue(shortcut,"TargetPath"),root))found.Add(file);
                } catch(System.Runtime.InteropServices.COMException) {}
                  catch(System.Reflection.TargetInvocationException) {}
                finally {if(shortcut!=null)System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shortcut);}
            }
            foreach(string child in Directory.GetDirectories(folder))FindShortcuts(shell,child,root,found);
        } catch(UnauthorizedAccessException) {} catch(IOException) {}
    }
#if UPDATER_TEST
    public static string[] TestShortcutFolders;
#endif
    public static List<string> CaptureShortcuts(string root) {
        root=Full(root);
        string[] folders={Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
            Environment.GetFolderPath(Environment.SpecialFolder.CommonDesktopDirectory),
            Environment.GetFolderPath(Environment.SpecialFolder.Programs),Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),@"Microsoft\Internet Explorer\Quick Launch\User Pinned")};
#if UPDATER_TEST
        if(TestShortcutFolders!=null)folders=TestShortcutFolders;
#endif
        var found=new List<string>();object shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        try {foreach(string folder in folders)FindShortcuts(shell,folder,root,found);}
        finally {System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell);}
        return found;
    }
    public static void RetargetShortcuts(string oldRoot,string newRoot,IEnumerable files) {
        oldRoot=Full(oldRoot);newRoot=Full(newRoot);
        if(String.Equals(oldRoot,newRoot,StringComparison.OrdinalIgnoreCase) || files==null)return;
        object shell=Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
        try {foreach(object item in files) {
            string file=Convert.ToString(item);if(!File.Exists(file))continue;
            object shortcut=OpenShortcut(shell,file);
            try {
                if(!OwnedPath(ShortcutValue(shortcut,"TargetPath"),oldRoot))continue;
                foreach(string field in new[]{"TargetPath","WorkingDirectory","IconLocation"}) {
                    string value=ShortcutValue(shortcut,field);
                    if(OwnedPath(value,oldRoot))Com(shortcut,field,System.Reflection.BindingFlags.SetProperty,newRoot+value.Substring(oldRoot.Length));
                }
                Com(shortcut,"Save",System.Reflection.BindingFlags.InvokeMethod);
            } finally {System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shortcut);}
        }} finally {System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell);}
    }
    static string LocalRecord(string root) {
        string marker=Path.Combine(root,"LOCAL-DEPLOYMENT.json");
        if(!File.Exists(marker))return "";
        string path=Full(Text(Object(File.ReadAllText(marker,Utf8)),"path"));NoLinks(path);
        var record=Object(File.ReadAllText(path,Utf8));
        if(!String.Equals(Full(Text(record,"runtime")),Full(root),StringComparison.OrdinalIgnoreCase))
            throw new IOException("本机部署记录已指向另一份安装。");
        return path;
    }
    static void SaveLocalRecord(IDictionary<string,object> job,string original,string target,Dictionary<string,object> release) {
        string path=Text(job,"local_record");if(path=="")return;
        NoLinks(path);var record=Object(File.ReadAllText(path,Utf8));
        if(!String.Equals(Full(Text(record,"runtime")),Full(original),StringComparison.OrdinalIgnoreCase))
            throw new IOException("更新期间本机部署记录已改变，恢复信息已保留。");
        record["runtime"]=target;record["version"]=Text(release,"latest_version");record["archive_sha256"]=Text(release,"sha256");
        record.Remove("component_overrides");
        Save(Path.Combine(target,"LOCAL-DEPLOYMENT.json"),new {path=path});
        string pending=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try {Save(pending,record);File.Replace(pending,path,null);}
        finally {if(File.Exists(pending))File.Delete(pending);}
    }
    public static string CompletedRoot(string dir,string original) {
        string file=Path.Combine(dir,"result.json");
        if(!File.Exists(file))return Full(original);
        var result=Object(File.ReadAllText(file,Utf8));string root=Full(Text(result,"root"));
        if(!String.Equals(root,UpdateRoot(original,Text(result,"version")),StringComparison.OrdinalIgnoreCase) ||
           Text(ReadInstall(root),"version")!=Text(result,"version") || Kind(root)!=Text(result,"kind"))
            throw new IOException("更新完成记录与新安装目录不符。");
        return root;
    }
    public static string AssetUrl(string value) {
        Uri uri;
        if(!Uri.TryCreate(value,UriKind.Absolute,out uri) || uri.Scheme!="https" || uri.UserInfo!="" || uri.Port!=443 ||
           uri.Host!="github.com" || !uri.AbsolutePath.StartsWith("/"+Repository+"/releases/download/",StringComparison.Ordinal))
            throw new InvalidDataException("更新附件地址不属于 UMV 官方发布仓库。");
        return value;
    }
    static HttpWebRequest Request(string url) {
        ServicePointManager.SecurityProtocol=SecurityProtocolType.Tls12;
        var request=(HttpWebRequest)WebRequest.Create(url);
#if UPDATER_TEST
        if(TestRequest!=null)request=TestRequest(url);
#endif
        request.UserAgent="UMV-Updater/1";request.Accept="application/vnd.github+json";
        request.Timeout=20000;request.ReadWriteTimeout=30000;
#if UPDATER_TEST
        request.Timeout=TestTimeout;request.ReadWriteTimeout=TestTimeout;
#endif
        request.UseDefaultCredentials=false;request.Credentials=null;request.CookieContainer=null;
        return request;
    }
#if UPDATER_TEST
    public static Func<string,string> TestText;
    public static Func<string,HttpWebRequest> TestRequest;
    public static int RetryDelay=1000;
    public static int TestTimeout=20000;
    public static int SlowSeconds=20;
    public static Action<Dictionary<string,object>,string> TestDownload;
#endif
    static string GetText(string url) {
#if UPDATER_TEST
        if(TestText!=null)return TestText(url);
#endif
        Exception last=null;
        for(int attempt=0;attempt<3;attempt++) {
            try {return GetTextOnce(url);}
            catch(WebException e) {
                var response=e.Response as HttpWebResponse;
                bool retry=response==null || (int)response.StatusCode==429 || (int)response.StatusCode>=500;
                if(response!=null)response.Close();
                if(!retry)throw;
                last=e;
            } catch(IOException e) {last=e;}
            if(attempt<2) {Progress("检查版本连接失败，正在重试（"+(attempt+2)+"/3）…",0);Pause();}
        }
        throw new IOException("无法连接版本服务器，请稍后重试。",last);
    }
    static void Pause() {
#if UPDATER_TEST
        Thread.Sleep(RetryDelay);
#else
        Thread.Sleep(1000);
#endif
    }
    static string GetTextOnce(string url) {
        using(var response=(HttpWebResponse)Request(url).GetResponse())
        using(var reader=new StreamReader(response.GetResponseStream(),Utf8)) {
            var sb=new StringBuilder();char[] buffer=new char[8192];int n;
            while((n=reader.Read(buffer,0,buffer.Length))>0) {
                sb.Append(buffer,0,n);if(sb.Length>4*1024*1024)throw new InvalidDataException("版本响应过大。");
            }
            return sb.ToString();
        }
    }
    public static Dictionary<string,object> ReleaseResult(string current,string kind,Dictionary<string,object> release) {
        if((release.ContainsKey("draft") && Convert.ToBoolean(release["draft"])) ||
           (release.ContainsKey("prerelease") && Convert.ToBoolean(release["prerelease"]))) throw new InvalidDataException("不是正式发布版本。");
        string latest=Text(release,"tag_name");int compared=Compare(latest,current);
        string expected="umv-"+latest.TrimStart('v')+"-windows-x64-"+(kind=="portable"?"portable.zip":"setup.exe");
        var result=new Dictionary<string,object>{{"status",compared>0?"available":"current"},{"current_version",current},
            {"latest_version",latest.TrimStart('v')},{"package_kind",kind},{"release_url",Text(release,"html_url")},
            {"download_url",""},{"asset_name",""},{"sha256",""},{"bytes",0},{"checksums_url",""}};
        var assets=release.ContainsKey("assets")?release["assets"] as IEnumerable:null;
        if(assets!=null) foreach(var value in assets) {
            var asset=value as Dictionary<string,object>;if(asset==null)continue;
            string name=Text(asset,"name");
            if(name=="SHA256SUMS.txt")result["checksums_url"]=AssetUrl(Text(asset,"browser_download_url"));
            if(name!=expected)continue;
            result["download_url"]=AssetUrl(Text(asset,"browser_download_url"));result["asset_name"]=name;
            long bytes;if(!Int64.TryParse(Text(asset,"size"),out bytes) || bytes<=0)throw new InvalidDataException("更新包大小无效。");
            result["bytes"]=bytes;
            string digest=Text(asset,"digest");
            if(Regex.IsMatch(digest,@"^sha256:[a-fA-F0-9]{64}$"))result["sha256"]=digest.Substring(7).ToLowerInvariant();
        }
        if(compared>0 && Text(result,"download_url")=="")throw new InvalidDataException("最新版本尚未提供当前发行类型的下载包。");
        return result;
    }
    public static Dictionary<string,object> Check(string root) {
        var install=ReadInstall(root);
        var result=ReleaseResult(Text(install,"version"),Kind(root),Object(GetText(ApiUrl)));
        if(Text(result,"status")=="available" && Text(result,"sha256")=="") {
            string url=Text(result,"checksums_url");if(url=="")throw new InvalidDataException("新版缺少下载校验值。");
            foreach(string line in GetText(url).Split('\n')) {
                var m=Regex.Match(line.Trim(),@"^([a-fA-F0-9]{64})\s+\*?(.+)$");
                if(m.Success && m.Groups[2].Value==Text(result,"asset_name"))result["sha256"]=m.Groups[1].Value.ToLowerInvariant();
            }
            if(Text(result,"sha256")=="")throw new InvalidDataException("校验清单中没有对应更新包。");
        }
        return result;
    }
    public static string Hash(string file) {
        using(var sha=SHA256.Create())using(var input=File.OpenRead(file))return BitConverter.ToString(sha.ComputeHash(input)).Replace("-","").ToLowerInvariant();
    }
    public static void Download(Dictionary<string,object> info,string file) {
        string url=AssetUrl(Text(info,"download_url")),expected=Text(info,"sha256");
        if(!Regex.IsMatch(expected,@"^[a-fA-F0-9]{64}$"))throw new InvalidDataException("缺少有效 SHA-256。");
        long size=Convert.ToInt64(info["bytes"]),received=0;
#if UPDATER_TEST
        if(TestDownload!=null) {
            TestDownload(info,file);
            if(new FileInfo(file).Length!=size || Hash(file)!=expected)throw new InvalidDataException("更新包校验失败。");
            return;
        }
#endif
        if(size<=0)throw new InvalidDataException("更新包大小无效。");
        // These mirrors already serve the installer's media dependencies. Metadata
        // and the expected digest still come from the official GitHub release.
        string[] sources={url,"https://gh-proxy.org/"+url,"https://ghfast.top/"+url};
        Exception last=null;
        using(var output=new FileStream(file,FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None)) {
            for(int attempt=0;attempt<sources.Length*2;attempt++) {
                string source=sources[attempt%sources.Length];
                string label=attempt%sources.Length==0?"GitHub":"备用源 "+(attempt%sources.Length);
                received=output.Length;
                Progress("正在连接下载（"+label+"，尝试 "+(attempt+1)+"/"+(sources.Length*2)+"）…",(int)(received*55/size));
                try {
                    var request=Request(source);request.Accept="application/octet-stream";
                    if(received>0)request.AddRange(received);
                    using(var response=(HttpWebResponse)request.GetResponse()) {
                        if(response.StatusCode==HttpStatusCode.PartialContent) {
                            string range=response.Headers[HttpResponseHeader.ContentRange]??"";
                            var match=Regex.Match(range,@"^bytes (\d+)-(\d+)/(\d+)$");
                            long start,end,total;
                            if(!match.Success || !Int64.TryParse(match.Groups[1].Value,out start) ||
                               !Int64.TryParse(match.Groups[2].Value,out end) || !Int64.TryParse(match.Groups[3].Value,out total) ||
                               start!=received || total!=size || end!=size-1)
                                throw new InvalidDataException("下载源返回了错误的续传范围。");
                        } else if(response.StatusCode==HttpStatusCode.OK) {
                            received=0;output.SetLength(0);
                        } else throw new IOException("下载源返回了意外状态："+(int)response.StatusCode);
                        if(response.ContentLength>=0 && response.ContentLength!=size-received)
                            throw new InvalidDataException("下载源返回的文件大小与官方发布信息不符。");
                        output.Position=received;
                        using(var input=response.GetResponseStream()) {
                            var watch=Stopwatch.StartNew();long started=received;
                            byte[] buffer=new byte[256*1024];int n;
                            while((n=input.Read(buffer,0,buffer.Length))>0) {
                                received+=n;if(received>size)throw new InvalidDataException("下载大小超过发布信息。");
                                output.Write(buffer,0,n);
                                Progress("正在下载新版（"+label+"，"+(received/1048576)+" / "+(size/1048576)+" MB）",(int)(received*55/size));
                                int slowSeconds=20;
#if UPDATER_TEST
                                slowSeconds=SlowSeconds;
#endif
                                if(watch.Elapsed.TotalSeconds>=slowSeconds) {
                                    if((received-started)/watch.Elapsed.TotalSeconds<64*1024)
                                        throw new IOException("下载源速度过慢，切换来源续传。");
                                    watch.Restart();started=received;
                                }
                            }
                        }
                    }
                    if(received!=size)throw new IOException("下载连接中断，准备续传。");
                    output.Flush();output.Position=0;
                    string digest;
                    using(var sha=SHA256.Create())digest=BitConverter.ToString(sha.ComputeHash(output)).Replace("-","");
                    if(!String.Equals(digest,expected,StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("下载包校验失败，将换源重新下载。");
                    return;
                } catch(WebException e) {
                    if(e.Response!=null)e.Response.Close();last=e;
                } catch(InvalidDataException e) {last=e;output.SetLength(0);}
                  catch(IOException e) {last=e;}
                // A complete but unverified file must never be resumed at EOF.
                if(output.Length>=size)output.SetLength(0);
                if(attempt<sources.Length*2-1) {
                    Progress("下载连接失败或过慢，正在切换来源续传…",(int)(output.Length*55/size));Pause();
                }
            }
        }
        throw new IOException("新版下载失败：已重试 GitHub 和备用下载源。原安装未改动，请稍后重试。",last);
    }
    public static void Extract(string archive,string target,string version) {
        Directory.CreateDirectory(target);string prefix="umv-"+version+"/";
        using(var zip=ZipFile.OpenRead(archive))foreach(var entry in zip.Entries) {
            if(!entry.FullName.StartsWith(prefix,StringComparison.Ordinal))throw new InvalidDataException("压缩包目录与版本不一致。");
            string relative=entry.FullName.Substring(prefix.Length);
            if(relative=="")continue;
            if(relative.Contains("\\") || relative.Contains(":") || relative.Split('/').Any(p=>p==".." || p=="."))throw new InvalidDataException("压缩包包含非法路径。");
            string path=Path.GetFullPath(Path.Combine(target,relative));if(!Below(path,target))throw new InvalidDataException("压缩包路径越界。");
            if(entry.FullName.EndsWith("/")){Directory.CreateDirectory(path);continue;}
            Directory.CreateDirectory(Path.GetDirectoryName(path));entry.ExtractToFile(path,false);
        }
        var manifest=ReadInstall(target);if(Text(manifest,"version")!=version)throw new InvalidDataException("新版清单版本不符。");
        foreach(var pair in (Dictionary<string,object>)manifest["files"]) {
            string path=Path.Combine(target,pair.Key);
            if(!Below(path,target) || pair.Key.Contains(":") || !File.Exists(path))throw new InvalidDataException("新版文件缺失或路径非法。");
            var entry=(Dictionary<string,object>)pair.Value;
            if(Hash(path)!=Text(entry,"sha256"))throw new InvalidDataException("新版文件校验失败。");
        }
    }
    public static Dictionary<string,object> CheckCached(string root) {
        var manifest=ReadInstall(root);
        string folder=Path.Combine(root,"portable_config/cache/runtime");
        string cache=Path.Combine(folder,"update-check.json");
        try {
            if(File.Exists(cache) && DateTime.UtcNow-File.GetLastWriteTimeUtc(cache)<TimeSpan.FromMinutes(15)) {
                var cached=Object(File.ReadAllText(cache,Utf8));
                if(Text(cached,"current_version")==Text(manifest,"version") && Text(cached,"package_kind")==Kind(root))return cached;
            }
        } catch(IOException) {} catch(ArgumentException) {}
        var result=Check(root);
        try {
            Directory.CreateDirectory(folder);string pending=cache+"."+Guid.NewGuid().ToString("N");Save(pending,result);
            try {if(File.Exists(cache))File.Replace(pending,cache,null);else File.Move(pending,cache);}
            finally {if(File.Exists(pending))File.Delete(pending);}
        } catch(IOException) {} catch(UnauthorizedAccessException) {}
        return result;
    }
    public static string Quote(string value) {
        var output=new StringBuilder("\"");int slashes=0;
        foreach(char c in value) {
            if(c=='\\'){slashes++;continue;}
            if(c=='\"'){output.Append('\\',slashes*2+1);output.Append(c);slashes=0;continue;}
            output.Append('\\',slashes);slashes=0;output.Append(c);
        }
        output.Append('\\',slashes*2);output.Append('\"');return output.ToString();
    }

    static string LastCommandError="";
    static int Run(string file,string args,string cwd,int timeout) {
        var start=new ProcessStartInfo(file,args){UseShellExecute=false,CreateNoWindow=true,WindowStyle=ProcessWindowStyle.Hidden,WorkingDirectory=cwd,RedirectStandardOutput=true,RedirectStandardError=true};
        start.EnvironmentVariables["PSModulePath"]=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),@"WindowsPowerShell\v1.0\Modules")+";"+Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),@"WindowsPowerShell\Modules");
        if(String.Equals(Path.GetFileName(file),"powershell.exe",StringComparison.OrdinalIgnoreCase)) {
            start.StandardOutputEncoding=Encoding.Default;start.StandardErrorEncoding=Encoding.Default;
        }
        using(var p=Process.Start(start)) {
            var output=p.StandardOutput.ReadToEndAsync();var error=p.StandardError.ReadToEndAsync();
            if(!p.WaitForExit(timeout))throw new IOException("操作超时："+Path.GetFileName(file));
            Task.WaitAll(output,error);LastCommandError=error.Result.Trim();
            if(LastCommandError.Length>3000)LastCommandError=LastCommandError.Substring(LastCommandError.Length-3000);
            return p.ExitCode;
        }
    }
    static void Script(string root,string name,string extra="",bool optional=false) {
        string path=Path.Combine(root,"portable_config","windows",name);
        if(optional && !File.Exists(path))return;
        string ps=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),@"WindowsPowerShell\v1.0\powershell.exe");
        int code=Run(ps,"-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "+Quote(path)+" "+extra,Path.GetTempPath(),180000);
        if(code!=0)throw new IOException("步骤失败："+name+"（"+code+"）\n"+LastCommandError);
    }
    static void WaitForUninstall(string root,string log) {
        // Inno's launcher exits before its temporary uninstaller finishes.
        // Its delayed deletion must finish before the same path is reused.
        var deadline=DateTime.UtcNow.AddSeconds(90);
        while(DateTime.UtcNow<deadline) {
            bool closed=false;
            try {using(var file=new FileStream(log,FileMode.Open,FileAccess.Read,FileShare.ReadWrite))using(var reader=new StreamReader(file,Utf8))closed=reader.ReadToEnd().Contains("Log closed.");}
            catch(IOException) {}
            if(closed && !File.Exists(Path.Combine(root,"unins000.exe")) && !File.Exists(Path.Combine(root,"unins000.dat")))return;
            Thread.Sleep(100);
        }
        throw new IOException("卸载器尚未完成清理，已停止更新并保留下载包和恢复副本。");
    }
    public static void DeleteTree(string target,string expected) {
        if(!String.Equals(Full(target),Full(expected),StringComparison.OrdinalIgnoreCase))throw new IOException("清理目标不一致。");
        SafeRoot(target);if(!Directory.Exists(target))return;
        // Validate the complete tree before any recursive deletion. Never follow links.
        ValidateTree(target);
        foreach(string file in Directory.GetFiles(target,"*",SearchOption.AllDirectories))File.SetAttributes(file,FileAttributes.Normal);
        Directory.Delete(target,true);
    }
    static void ValidateTree(string path) {
        NoLinks(path);
        foreach(string child in Directory.GetFileSystemEntries(path)) {
            NoLinks(child);if(Directory.Exists(child))ValidateTree(child);
        }
    }
    static void CopyTree(string source,string destination) {
        ValidateTree(source);Directory.CreateDirectory(destination);
        foreach(string file in Directory.GetFiles(source))File.Copy(file,Path.Combine(destination,Path.GetFileName(file)),false);
        foreach(string dir in Directory.GetDirectories(source))CopyTree(dir,Path.Combine(destination,Path.GetFileName(dir)));
    }
    [System.Runtime.InteropServices.DllImport("kernel32.dll",CharSet=System.Runtime.InteropServices.CharSet.Unicode,SetLastError=true)]
    static extern bool WritePrivateProfileString(string section,string key,string value,string file);
    static bool Elevated() {
        return new System.Security.Principal.WindowsPrincipal(System.Security.Principal.WindowsIdentity.GetCurrent()).IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator);
    }
    static string Self { get { return Process.GetCurrentProcess().MainModule.FileName; } }
    static void Begin(string root) {
        ReadInstall(root);
        string dir=Path.Combine(Path.GetTempPath(),"umv-update-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(dir);
        string helper=Path.Combine(dir,"umv-updater.exe");File.Copy(Self,helper);
        // Persist installation choices before the old uninstaller removes them.
        string options=Path.Combine(root,"INSTALLATION.ini");if(File.Exists(options))File.Copy(options,Path.Combine(dir,"INSTALLATION.ini"));
        string mode=Path.Combine(root,"portable_config/windows/installation-mode.flag");
        string state=Path.Combine(root,"portable_config/windows/shell-state.json");
        bool machine=Kind(root)=="installer" || (File.Exists(state) && File.ReadAllText(state).Contains("HKLM"));
        Save(Path.Combine(dir,"job.json"),new { root=Full(root),kind=Kind(root),version=Text(ReadInstall(root),"version"),
            manifest_sha256=Hash(Path.Combine(root,"RELEASE-MANIFEST.json")),maintain=!File.Exists(mode)||File.ReadAllText(mode).Trim()=="enabled",
            shortcuts=CaptureShortcuts(root),broker=true,elevate=machine && !Elevated() });
        // Keep a temp broker at the caller's privilege level, so the new player
        // is not accidentally restarted as administrator after UAC elevation.
        var start=new ProcessStartInfo(helper,"--broker"){UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=dir,WindowStyle=ProcessWindowStyle.Hidden};
        try { Process.Start(start); } catch { DeleteTree(dir,dir);throw; }
    }
    public static void Apply(string dir) {
        if(!Below(dir,Path.GetTempPath()) || !Regex.IsMatch(Path.GetFileName(dir),@"^umv-update-[a-f0-9]{32}$"))throw new IOException("更新工作目录无效。");
        NoLinks(dir);
        var job=Object(File.ReadAllText(Path.Combine(dir,"job.json"),Utf8));string root=Text(job,"root"),kind=Text(job,"kind");
        SafeRoot(root);
        string mutexName="Local\\UMV.Update."+BitConverter.ToString(SHA256.Create().ComputeHash(Utf8.GetBytes(Path.GetDirectoryName(root).ToUpperInvariant()))).Replace("-","");
        using(var gate=new Mutex(false,mutexName)) {
            bool acquired=false;
            try { try{acquired=gate.WaitOne(0);}catch(AbandonedMutexException){acquired=true;}
                if(!acquired)throw new IOException("此安装已有更新正在进行。");
                if(Hash(Path.Combine(root,"RELEASE-MANIFEST.json"))!=Text(job,"manifest_sha256") || Kind(root)!=kind)throw new IOException("安装在检查后发生了变化，请重新检查更新。");
                Progress("正在检查最新正式版本…",0);var release=Check(root);
                if(Text(release,"status")!="available"){Progress("当前没有可用更新。",100);return;}
                string target=UpdateRoot(root,Text(release,"latest_version"));CheckTarget(root,target);
                if(!job.ContainsKey("shortcuts"))job["shortcuts"]=CaptureShortcuts(root);
                job["local_record"]=LocalRecord(root);Save(Path.Combine(dir,"job.json"),job);
                ValidateTree(root);
                long oldBytes=Directory.GetFiles(root,"*",SearchOption.AllDirectories).Sum(f=>new FileInfo(f).Length);
                var disk=new DriveInfo(Path.GetPathRoot(dir));
                if(disk.AvailableFreeSpace<oldBytes*2+Convert.ToInt64(release["bytes"])*4+100*1024*1024)
                    throw new IOException("临时目录所在磁盘空间不足，原安装保持不变。");
                string payload=Path.Combine(dir,Text(release,"asset_name"));Download(release,payload);
                string stage=Path.Combine(dir,"new");
                if(kind=="portable"){Progress("正在校验新版文件…",58);Extract(payload,stage,Text(release,"latest_version"));}
                ValidateTree(root);CheckTarget(root,target);
                Progress("正在关闭 UMV 并保存恢复副本…",62);
                Script(root,"install-association-guard.ps1",kind=="installer"?"-DisableAllUsers":"-Disable");
                Script(root,"uninstall-runtime.ps1");
                string backup=Path.Combine(dir,"previous");CopyTree(root,backup);
                Save(Path.Combine(dir,"recovery.json"),new {root=root,target=target,kind=kind,package=payload,backup=backup,version=Text(release,"latest_version")});
                Progress("正在卸载旧版并还原 Windows 集成…",68);
                if(kind=="installer") {
                    string uninstall=Path.Combine(root,"unins000.exe");
                    if(!File.Exists(uninstall))throw new IOException("安装版卸载程序缺失；更新包已保留。");
                    int code=Run(uninstall,"/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG="+Quote(Path.Combine(dir,"uninstall.log")),dir,240000);
                    if(code!=0)throw new IOException("卸载失败（"+code+"），更新包和恢复副本已保留。");
                    WaitForUninstall(root,Path.Combine(dir,"uninstall.log"));
                } else {
                    Script(root,"uninstall-portable.ps1");
                }
                for(int i=0;i<20 && Directory.Exists(root);i++) {
                    try{DeleteTree(root,root);break;}catch(IOException){if(i==19)throw;Thread.Sleep(250);}
                }
                if(Directory.Exists(root))throw new IOException("旧目录仍存在，已停止安装。");
                CheckTarget(root,target);
                Progress("正在安装新版…",80);
                if(kind=="portable") {
                    CopyTree(stage,target);
                    if(!Convert.ToBoolean(job["maintain"]))File.WriteAllText(Path.Combine(target,"portable_config/windows/installation-mode.flag"),"disabled",Utf8);
                    Script(target,"install-shell.ps1");Script(target,"install-media-source.ps1");
                    if(Convert.ToBoolean(job["maintain"]))Script(target,"install-association-guard.ps1");
                } else {
                    string args="/VERYSILENT /SUPPRESSMSGBOXES /SP- /NORESTART /NORESTARTAPPLICATIONS /DIR="+Quote(target)+" /LOG="+Quote(Path.Combine(dir,"install.log"))+" /UMVREUSEMEDIA="+Quote(Path.Combine(backup,"portable_config/windows/ffmpeg"));
                    string ini=Path.Combine(dir,"INSTALLATION.ini");
                    if(File.Exists(ini)) {
                        if(!WritePrivateProfileString("Setup","Dir",target,ini))throw new IOException("无法更新保存的安装位置。");
                        args+=" /LOADINF="+Quote(ini);
                    }
                    else args+=" /TASKS="+Quote(Convert.ToBoolean(job["maintain"])?"maintainassociations":"!maintainassociations");
                    int code=Run(payload,args,dir,900000);
                    if(code!=0)throw new IOException("新版安装失败（"+code+"）。可重新运行已下载的安装包："+payload);
                }
                if(Text(ReadInstall(target),"version")!=Text(release,"latest_version") || Kind(target)!=kind)throw new IOException("安装结果与目标版本或发行类型不符。");
                Save(Path.Combine(dir,"result.json"),new {root=target,version=Text(release,"latest_version"),kind=kind});
                SaveLocalRecord(job,root,target,release);
                Progress("更新完成，正在启动 UMV…",100);
                if(!job.ContainsKey("broker") || !Convert.ToBoolean(job["broker"])) {
                    RetargetShortcuts(root,target,job["shortcuts"] as IEnumerable);
                    Process.Start(new ProcessStartInfo(Path.Combine(target,"umv.exe"),"--idle=yes --force-window=yes"){UseShellExecute=true,WorkingDirectory=target});
                }
            } finally {if(acquired)gate.ReleaseMutex();}
        }
    }
    static int Broker(string dir) {
        if(!Below(dir,Path.GetTempPath()) || !Regex.IsMatch(Path.GetFileName(dir),@"^umv-update-[a-f0-9]{32}$"))throw new IOException("更新工作目录无效。");
        NoLinks(dir);var job=Object(File.ReadAllText(Path.Combine(dir,"job.json"),Utf8));
        var start=new ProcessStartInfo(Self,"--apply"){UseShellExecute=true,WorkingDirectory=dir};
        if(Convert.ToBoolean(job["elevate"]))start.Verb="runas";
        using(var worker=Process.Start(start)) {worker.WaitForExit();if(worker.ExitCode!=0)return worker.ExitCode;}
        string original=Text(job,"root"),root=CompletedRoot(dir,original);ReadInstall(root);
        if(job.ContainsKey("shortcuts"))RetargetShortcuts(original,root,job["shortcuts"] as IEnumerable);
        Process.Start(new ProcessStartInfo(Path.Combine(root,"umv.exe"),"--idle=yes --force-window=yes"){UseShellExecute=true,WorkingDirectory=root});
        ScheduleCleanup(dir);return 0;
    }
    static void ScheduleCleanup(string dir) {
        if(!Below(dir,Path.GetTempPath()) || !Regex.IsMatch(Path.GetFileName(dir),@"^umv-update-[a-f0-9]{32}$"))return;
        ValidateTree(dir);
        string literal=dir.Replace("'","''");int pid=Process.GetCurrentProcess().Id;
        string script="$ErrorActionPreference='Stop'; $p=Get-Process -Id "+pid+" -ErrorAction SilentlyContinue; if($p){$p.WaitForExit()}; "+
            "$target='"+literal+"'; $temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()); $resolved=[IO.Path]::GetFullPath($target); "+
            "if(!$resolved.StartsWith($temp,[StringComparison]::OrdinalIgnoreCase)){exit 1}; "+
            "if((Get-Item -LiteralPath $resolved -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){exit 1}; "+
            "Remove-Item -LiteralPath $resolved -Recurse -Force";
        string ps=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),@"WindowsPowerShell\v1.0\powershell.exe");
        var cleanup=new ProcessStartInfo(ps,"-NoLogo -NoProfile -NonInteractive -EncodedCommand "+Convert.ToBase64String(Encoding.Unicode.GetBytes(script))){UseShellExecute=false,CreateNoWindow=true,WindowStyle=ProcessWindowStyle.Hidden,WorkingDirectory=Path.GetTempPath()};
        cleanup.EnvironmentVariables["PSModulePath"]=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),@"WindowsPowerShell\v1.0\Modules")+";"+Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),@"WindowsPowerShell\Modules");
        Process.Start(cleanup);
    }
    static void WriteJson(object value) {
        using(var writer=new StreamWriter(Console.OpenStandardOutput(),Utf8)) {writer.WriteLine(Json.Serialize(value));}
    }
    [STAThread] public static int Main(string[] args) {
        try {
            string mode=args.Length>0?args[0]:"--update";
            string root=args.Length>1?Full(args[1]):Full(Path.GetDirectoryName(Self));
            if(mode=="--check" || mode=="--check-fresh") {
                try {WriteJson(mode=="--check"?CheckCached(root):Check(root));return 0;}
                catch(Exception e){WriteJson(new {status="error",message=e.Message});return 1;}
            }
            if(mode=="--update"){Begin(root);return 0;}
            if(mode=="--broker")return Broker(Path.GetDirectoryName(Self));
            if(mode!="--apply")throw new ArgumentException("用法：umv-updater.exe --check|--update [安装目录]");
            Application.EnableVisualStyles();Application.SetCompatibleTextRenderingDefault(false);
            using(var form=new Form {Text="UMV 更新",ClientSize=new Size(480,140),StartPosition=FormStartPosition.CenterScreen,FormBorderStyle=FormBorderStyle.FixedDialog,MaximizeBox=false,MinimizeBox=true}) {
                var label=new Label {Left=20,Top=22,Width=440,Height=46,Text="正在准备更新…"};
                var bar=new ProgressBar {Left=20,Top=85,Width=440,Height=20};form.Controls.Add(label);form.Controls.Add(bar);
                bool busy=true,success=false;
                form.FormClosing+=(s,e)=>{if(busy)e.Cancel=true;};
                Progress=(message,percent)=>form.BeginInvoke((Action)(()=>{label.Text=message;bar.Value=Math.Max(0,Math.Min(100,percent));}));
                form.Shown+=async(s,e)=>{
                    string work=Path.GetDirectoryName(Self);
                    try {await Task.Run(()=>Apply(work));success=true;}
                    catch(Exception error){File.WriteAllText(Path.Combine(work,"update-error.log"),error.ToString(),Utf8);MessageBox.Show(form,error.Message+"\n\n恢复文件和日志保留在：\n"+work,"UMV 更新未完成",MessageBoxButtons.OK,MessageBoxIcon.Error);}
                    finally {
                        busy=false;
                        if(success) {
                            var job=Object(File.ReadAllText(Path.Combine(work,"job.json"),Utf8));
                            if(!job.ContainsKey("broker") || !Convert.ToBoolean(job["broker"]))ScheduleCleanup(work);
                        }
                        form.Close();
                    }
                };
                Application.Run(form);return success?0:1;
            }
        }catch(Exception e){MessageBox.Show(e.Message,"UMV 更新",MessageBoxButtons.OK,MessageBoxIcon.Error);return 1;}
    }
}
}
