// Exercise the production LRU using a delayed source, without relying on a
// particular physical disk being slow at test time.
#ifndef VIEWER_MEDIA_SOURCE_CPP
#define VIEWER_MEDIA_SOURCE_CPP "../windows/media-source.cpp"
#endif
#define wmain media_source_server_main
#include VIEWER_MEDIA_SOURCE_CPP
#undef wmain
#include <future>
#include <iostream>

class DelayedSource final:public MediaSource {
public:
    std::atomic<bool> entered{false};bool delayed=false;
    uint64_t size()const override{return 1024*1024;}
    size_t metadataSize()const override{return 0;}
    Bytes read(uint64_t offset,size_t count)override{
        if(delayed&&offset>=256*1024){entered=true;std::this_thread::sleep_for(std::chrono::milliseconds(450));}
        return Bytes(count,static_cast<unsigned char>(offset/(256*1024)+1));
    }
};
int main(int argc,char**){
    auto backing=std::make_shared<DelayedSource>();
    auto neighbor=std::make_shared<DelayedSource>();
    BufferedSource active(backing),other(neighbor);
    require(active.read(0,32)==Bytes(32,1),"Warmup differs");
    require(other.read(0,32)==Bytes(32,1),"Neighbor warmup differs");
    backing->delayed=true;
    auto miss=std::async(std::launch::async,[&](){return active.read(256*1024,32);});
    while(!backing->entered)std::this_thread::yield();
    auto begin=Clock::now();
    require(other.read(0,32)==Bytes(32,1),"Neighbor cached payload differs");
    require(active.read(0,32)==Bytes(32,1),"Same-source cached payload differs");
    auto ms=std::chrono::duration<double,std::milli>(Clock::now()-begin).count();
    require(miss.get()==Bytes(32,2),"Miss payload differs");
    // Simultaneous misses for the same key must not double-account the cache.
    auto a=std::async(std::launch::async,[&](){return active.read(512*1024,32);});
    auto b=std::async(std::launch::async,[&](){return active.read(512*1024,32);});
    require(a.get()==Bytes(32,3)&&b.get()==Bytes(32,3),"Concurrent miss differs");
    std::cout<<"{\"cached_read_ms\":"<<ms<<",\"stats\":"<<active.stats()<<"}\n";
    if(argc==1)require(ms<100,"Slow I/O blocked cached playback");
    else require(ms>300,"Legacy global-lock contention did not reproduce");
    return 0;
}
