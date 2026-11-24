// Exercise production storage with odd dimensions, source alpha, HALF/FLOAT,
// mip edge replication, cache hits, cancellation and damaged cache recovery.
#define wmain viewer_worker_main
#include "../windows/viewer-large-image.cpp"
#undef wmain
class Pattern:public Reader {
public:
    int reads=0,failAfter=-1;
    Pattern(bool half,bool alpha){w=513;h=259;nativeHalf=half;hasAlpha=alpha;}
    Pixel value(int x,int y){return {float((x*17+y*3)%1024)/512-0.5f,float((x*7+y*11)%1024)/512,
        float((x*5+y*23)%1024)/512,hasAlpha?float((x+y)%32)/32:1.f};}
    void rows(int y,int n,std::vector<Pixel>& out)override{
        ++reads;out.resize(size_t(w)*n);for(int j=0;j<n;++j)for(int x=0;x<w;++x)out[size_t(j)*w+x]=value(x,y+j);
    }
    void packedRows(int y,int n,void* dst)override{
        if(failAfter>=0&&reads>=failAfter)throw std::runtime_error("Injected source failure");
        if(!nativeHalf){Reader::packedRows(y,n,dst);return;}++reads;auto out=(Imath::half*)dst;int c=hasAlpha?4:3;
        for(int j=0;j<n;++j)for(int x=0;x<w;++x){auto p=value(x,y+j);auto v=&p.r;
            for(int i=0;i<c;++i)out[(size_t(j)*w+x)*c+i]=Imath::half(v[i]);}
    }
};
int wmain(int argc,wchar_t** argv){try{
    require(argc==2,"test directory required");fs::path root=argv[1];fs::create_directories(root);
    for(bool half:{false,true})for(bool alpha:{false,true}){
        Pattern reader(half,alpha);auto source=root/(std::to_string(half)+std::to_string(alpha)+".source");
        {std::ofstream f(source);f<<GetTickCount64();}auto status=root/"status.json";
        image_tiles::Pyramid reference;reference.load(reader,status);
        fs::path target=viewer_paths::cacheRoot()/"image-tiles-v1"/(key(source)+".tiles");
        for(int pass=0;pass<3;++pass){
            if(pass==2){std::ofstream truncate(target,std::ios::binary|std::ios::trunc);truncate<<"bad";}
            int before=reader.reads;
            image_tiles::Pyramid disk;disk.allocate(reader,0);disk.load(reader,status,source);
            require(disk.diskBacked()&&disk.cacheHit()==(pass==1),"Incorrect cache reuse");
            require((reader.reads==before)==(pass==1),"Unexpected source decode");
            for(size_t l=0;l<disk.layers.size();++l){const auto& size=disk.layers[l];
                for(int y=0;y<size.h;++y)for(int x=0;x<size.w;++x){
                    auto a=reference.pixel(int(l),x,y),b=disk.pixel(int(l),x,y);
                    require(!memcmp(&a,&b,sizeof(Pixel)),"Disk changed source or mip pixels");
                }
                auto tile=disk.tileView(int(l),size.cols-1,size.rows-1);
                auto a=reference.pixel(int(l),size.w-1,size.h-1),b=tile.pixel(255,255);
                require(!memcmp(&a,&b,sizeof(Pixel)),"Padded tile edge changed");
            }
        }
        DeleteFileW(target.c_str());
        stopping=true;try{image_tiles::Pyramid disk;disk.allocate(reader,0);disk.load(reader,status,source);require(false,"Cancelled build accepted");}
        catch(const std::exception&){require(!fs::exists(target)&&!fs::exists(target.wstring()+L".pending"),"Cancelled cache was published");}
        stopping=false;
        reader.failAfter=reader.reads+1;
        bool failed=false;try{image_tiles::Pyramid disk;disk.allocate(reader,0);disk.load(reader,status,source);}
        catch(const std::exception&){failed=true;}
        require(failed&&!fs::exists(target)&&!fs::exists(target.wstring()+L".pending"),"Failed source left a usable cache");
    }
    // Tiny injected quota exercises the real eviction/lease code without huge
    // allocations. The test runner places its executable in an isolated cache.
    auto a=root/"lease-a.source",b=root/"lease-b.source",status=root/"lease.status";
    {std::ofstream f(a);f<<"a";}{std::ofstream f(b);f<<"b";}
    uint64_t size=4096+256*256*3*2;
    auto first=std::make_unique<image_tiles::DiskStore>(size);
    require(!first->prepare(a,256,256,3,true,1,status),"Expected cold lease fixture");
    Bytes payload(256*256*3*2,42);first->write(0,0,payload.data(),payload.size());first->publish(a,key(a));
    {image_tiles::DiskStore other(size);require(other.prepare(a,256,256,3,true,1,status),"Concurrent cache reuse failed");
        Bytes actual(payload.size());other.read(0,actual.data());require(actual==payload,"Concurrent read changed");}
    auto old=viewer_paths::cacheRoot()/"image-tiles-v1"/(key(a)+".tiles");
    bool rejected=false;try{image_tiles::DiskStore other(size);other.prepare(b,256,256,3,true,1,status);}
    catch(const std::exception&){rejected=true;}
    require(rejected&&fs::exists(old),"Evicted active source cache");first.reset();
    {image_tiles::DiskStore other(size);require(!other.prepare(b,256,256,3,true,1,status),"Expected new source cache");
        require(!fs::exists(old),"Unused cache was not evicted");}
    puts("PASS exact HALF/FLOAT RGB/RGBA mips/edges, reuse, truncation, cancellation, source failure, active leases, quota eviction");return 0;
}catch(const std::exception& e){fprintf(stderr,"%s\n",e.what());return 1;}}
