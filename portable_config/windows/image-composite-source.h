// Virtual merged-image inputs: never decode or copy Photoshop layer payloads.
// Included after File / MediaSource so all reads retain the existing bounds checks.
#include <zlib.h>
class MappedImageSource:public MediaSource {
protected:
    File file;
    Bytes prefix;
    struct Range {uint64_t start,source,length;};
    std::vector<Range> ranges;
    uint64_t total=0;
    void map(uint64_t source,uint64_t length){
        require(source<=file.size&&length<=file.size-source,"Truncated composite image");
        if(length){ranges.push_back({total,source,length});total+=length;}
    }
public:
    explicit MappedImageSource(const std::wstring& path):file(path){}
    uint64_t size()const override{return total;}
    size_t metadataSize()const override{return prefix.size();}
    Bytes read(uint64_t offset,size_t count)override{
        require(offset<=total&&count<=total-offset,"Invalid composite range");
        Bytes out;out.reserve(count);
        if(offset<prefix.size()){
            auto n=std::min<uint64_t>(count,prefix.size()-offset);
            out.insert(out.end(),prefix.begin()+offset,prefix.begin()+offset+n);offset+=n;count-=n;
        }
        auto it=std::upper_bound(ranges.begin(),ranges.end(),offset,
            [](uint64_t pos,const Range& r){return pos<r.start;});
        if(it!=ranges.begin())--it;
        while(count&&it!=ranges.end()){
            if(offset>=it->start&&offset<it->start+it->length){
                auto n=std::min<uint64_t>(count,it->start+it->length-offset);
                auto b=file.read(it->source+offset-it->start,size_t(n));
                out.insert(out.end(),b.begin(),b.end());offset+=n;count-=n;
            }
            ++it;
        }
        require(!count,"Incomplete composite range");return out;
    }
};
static uint64_t imageInteger(const Bytes& b,size_t pos,int bytes,bool little){
    require(pos<=b.size()&&size_t(bytes)<=b.size()-pos,"Truncated image integer");
    uint64_t n=0;for(int i=0;i<bytes;++i)n=(n<<8)|b[pos+(little?bytes-1-i:i)];return n;
}
static void imagePut(Bytes& b,size_t pos,uint64_t n,int bytes,bool little){
    for(int i=0;i<bytes;++i){b[pos+(little?i:bytes-1-i)]=n&255;n>>=8;}
    require(!n,"Composite image exceeds TIFF offset limit");
}
class TiffCompositeSource final:public MappedImageSource {
public:
    explicit TiffCompositeSource(const std::wstring& path):MappedImageSource(path){
        auto header=file.read(0,8);
        bool le=header[0]=='I'&&header[1]=='I';
        require(le||(header[0]=='M'&&header[1]=='M'),"Not a TIFF image");
        auto version=imageInteger(header,2,2,le);
        bool big=version==43;require(version==42||big,"Unsupported TIFF version");
        if(big){header=file.read(0,16);require(imageInteger(header,4,2,le)==8&&imageInteger(header,6,2,le)==0,"Invalid BigTIFF header");}
        auto ifd=imageInteger(header,big?8:4,big?8:4,le);
        auto n=imageInteger(file.read(ifd,big?8:2),0,big?8:2,le);
        require(n>0&&n<=4096,"Invalid TIFF directory");
        auto table=file.read(ifd+(big?8:2),size_t(n)*(big?20:12));
        struct Tag {uint16_t id,type;uint32_t count;Bytes data;size_t location=0;};
        std::vector<Tag> tags;
        std::vector<uint64_t> offsets,lengths;
        size_t metadata=0;
        const int sizes[]={0,1,1,2,4,8,1,1,2,4,8,4,8,0,0,0,8,8,8};
        for(size_t i=0;i<n;++i){
            size_t p=i*(big?20:12);
            auto id=imageInteger(table,p,2,le),type=imageInteger(table,p+2,2,le);
            // Preserve decoder/color/orientation tags; omit layers, EXIF/XMP,
            // thumbnails, SubIFDs and pointers into unexposed source data.
            bool keep=(id>=254&&id<=296)||id==301||id==317||id==318||id==319||
                id==320||(id>=322&&id<=325)||(id>=338&&id<=342)||
                id==347||(id>=529&&id<=532)||id==34675;
            if(!keep||id==288||id==289)continue;
            require(type<19&&sizes[type],"Unsupported TIFF tag type");
            auto count=imageInteger(table,p+4,big?8:4,le);
            require(count<=16*1024*1024/unsigned(sizes[type]),"TIFF metadata too large");
            size_t bytes=size_t(count)*sizes[type],v=p+(big?12:8);
            Bytes data;
            if(bytes<=size_t(big?8:4))data=Bytes(table.begin()+v,table.begin()+v+bytes);
            else data=file.read(imageInteger(table,v,big?8:4,le),bytes);
            metadata+=bytes;require(metadata<=32*1024*1024,"TIFF metadata budget exceeded");
            if(id==273||id==324||id==279||id==325){
                require(type==3||type==4||type==16,"Invalid TIFF strip/tile offsets");
                auto& list=(id==273||id==324)?offsets:lengths;
                require(list.empty(),"Ambiguous TIFF storage");
                for(size_t j=0;j<count;++j)list.push_back(imageInteger(data,j*sizes[type],sizes[type],le));
                data.resize(size_t(count)*4);type=4;
                for(size_t j=0;j<count;++j)imagePut(data,j*4,(id==273||id==324)?0:list[j],4,le);
            }
            require(type<16,"Unsupported extended TIFF metadata");
            tags.push_back({uint16_t(id),uint16_t(type),uint32_t(count),std::move(data),0});
        }
        require(!offsets.empty()&&offsets.size()==lengths.size(),"Missing TIFF composite strips/tiles");
        prefix.resize(8+2+tags.size()*12+4);
        prefix[0]=prefix[1]=le?'I':'M';imagePut(prefix,2,42,2,le);imagePut(prefix,4,8,4,le);
        imagePut(prefix,8,tags.size(),2,le);
        for(size_t i=0;i<tags.size();++i){
            auto& t=tags[i];size_t p=10+i*12;
            imagePut(prefix,p,t.id,2,le);imagePut(prefix,p+2,t.type,2,le);imagePut(prefix,p+4,t.count,4,le);
            if(t.data.size()<=4)t.location=p+8;
            else{
                if(prefix.size()%2)prefix.push_back(0);
                t.location=prefix.size();imagePut(prefix,p+8,t.location,4,le);prefix.resize(prefix.size()+t.data.size());
            }
            std::copy(t.data.begin(),t.data.end(),prefix.begin()+t.location);
        }
        total=prefix.size();
        for(auto& t:tags)if(t.id==273||t.id==324){
            for(size_t j=0;j<offsets.size();++j){
                imagePut(prefix,t.location+j*4,total,4,le);map(offsets[j],lengths[j]);
                require(total<=UINT32_MAX,"Composite TIFF exceeds 4 GiB");
            }
        }
        format="tiff";contentType="image/tiff";
    }
};
class PhotoshopCompositeSource final:public MappedImageSource {
    struct ZipBudget {
        inline static std::atomic<uint64_t> used{0};
        uint64_t bytes=0;
        void reserve(uint64_t n){
            uint64_t current=used.load();
            do {require(current+n<=384*1024*1024,"Concurrent ZIP composites exceed memory budget");}
            while(!used.compare_exchange_weak(current,current+n));
            bytes=n;
        }
        ~ZipBudget(){used-=bytes;}
    } budget;
    Bytes decoded;
public:
    explicit PhotoshopCompositeSource(const std::wstring& path):MappedImageSource(path){
        prefix=file.read(0,26);
        require(std::string(prefix.begin(),prefix.begin()+4)=="8BPS","Not a Photoshop image");
        auto version=imageInteger(prefix,4,2,false);
        require(version==1||version==2,"Unsupported Photoshop version");
        auto channels=imageInteger(prefix,12,2,false),height=imageInteger(prefix,14,4,false);
        auto width=imageInteger(prefix,18,4,false),depth=imageInteger(prefix,22,2,false);
        require(channels>0&&channels<=56&&height>0&&height<=300000&&width>0&&width<=300000,"Invalid Photoshop dimensions");
        imagePut(prefix,4,1,2,false);uint64_t pos=26;
        // Keep color-mode data and resources (including ICC), but seek over
        // the layer/mask section. Saved merged pixels are already composited.
        for(int i=0;i<2;++i){
            auto length=file.read(pos,4);auto n=imageInteger(length,0,4,false);pos+=4;
            require(n<=32*1024*1024,"Photoshop resources exceed metadata budget");
            prefix.insert(prefix.end(),length.begin(),length.end());
            auto data=file.read(pos,size_t(n));
            if(i==1){
                size_t r=0;
                while(r+7<=data.size()){
                    require(std::string(data.begin()+r,data.begin()+r+4)=="8BIM","Invalid Photoshop resource");
                    auto id=imageInteger(data,r+4,2,false);r+=6;
                    size_t nameBytes=size_t(data[r])+1;r+=(nameBytes+1)&~size_t(1);
                    auto length=imageInteger(data,r,4,false);r+=4;
                    require(length<=data.size()-r,"Truncated Photoshop resource");
                    // Version Info's HasRealMergedData flag is authoritative.
                    if(id==1057&&length>=5)require(data[r+4]!=0,"No saved merged image; save with Maximize Compatibility");
                    r+=size_t(length)+(length&1);
                }
            }
            prefix.insert(prefix.end(),data.begin(),data.end());pos+=n;
        }
        int sizeBytes=version==2?8:4;
        auto layers=imageInteger(file.read(pos,sizeBytes),0,sizeBytes,false);pos+=sizeBytes;
        require(layers<=file.size-pos,"Truncated Photoshop layers");pos+=layers;
        prefix.insert(prefix.end(),4,0);
        auto compression=file.read(pos,2);pos+=2;
        auto method=imageInteger(compression,0,2,false);
        require(method<=3,"Unsupported Photoshop composite compression");
        prefix.insert(prefix.end(),compression.begin(),compression.end());
        if(version==2&&method==1){
            auto rows=channels*height;require(rows<=16*1024*1024,"Photoshop row table too large");
            auto table=file.read(pos,size_t(rows)*4);pos+=rows*4;
            for(size_t i=0;i<rows;++i){
                auto count=imageInteger(table,i*4,4,false);
                require(count<=65535,"PSB compressed row exceeds PSD decoder limit");
                prefix.push_back(count>>8);prefix.push_back(count&255);
            }
        }
        require(pos<file.size,"Photoshop file has no saved composite image");
        if(method>=2){
            require(depth==8||depth==16||depth==32,"Unsupported ZIP composite bit depth");
            require(method!=3||depth!=32,"32-bit ZIP prediction is not supported");
            auto rowBytes=width*(depth/8),bytes=rowBytes*height*channels;
            // Bound both each composite and concurrent service allocations.
            require(bytes<=256*1024*1024,"ZIP composite exceeds 256 MiB decoding budget");
            budget.reserve(bytes);
            decoded.resize(size_t(bytes));
            z_stream stream{};require(inflateInit(&stream)==Z_OK,"Cannot initialize ZIP decoder");
            int status=Z_OK;bool complete=false;
            try{
                stream.next_out=decoded.data();stream.avail_out=uInt(decoded.size());
                while(status==Z_OK){
                    if(!stream.avail_in){
                        require(pos<file.size,"Truncated ZIP composite");
                        auto input=file.read(pos,size_t(std::min<uint64_t>(65536,file.size-pos)));pos+=input.size();
                        stream.next_in=input.data();stream.avail_in=uInt(input.size());
                        do{
                            status=inflate(&stream,Z_NO_FLUSH);
                            if(status==Z_STREAM_END)break;
                            require(status==Z_OK&&stream.avail_out>0,"Invalid or oversized ZIP composite");
                        }while(stream.avail_in);
                    }
                }
                complete=status==Z_STREAM_END&&stream.total_out==bytes;
            }catch(...){inflateEnd(&stream);throw;}
            inflateEnd(&stream);require(complete,"Incomplete ZIP composite");
            if(method==3){
                for(size_t row=0;row<height*channels;++row){
                    size_t start=row*size_t(rowBytes);
                    if(depth==8){
                        for(size_t x=1;x<width;++x)decoded[start+x]+=decoded[start+x-1];
                    }else{
                        uint16_t previous=uint16_t(imageInteger(decoded,start,2,false));
                        for(size_t x=1;x<width;++x){
                            previous=uint16_t(previous+imageInteger(decoded,start+x*2,2,false));
                            imagePut(decoded,start+x*2,previous,2,false);
                        }
                    }
                }
            }
            prefix[prefix.size()-2]=prefix.back()=0;
            total=prefix.size()+decoded.size();
            format="psd";contentType="image/vnd.adobe.photoshop";return;
        }
        total=prefix.size();map(pos,file.size-pos);
        format="psd";contentType="image/vnd.adobe.photoshop";
    }
    Bytes read(uint64_t offset,size_t count)override{
        if(decoded.empty())return MappedImageSource::read(offset,count);
        require(offset<=total&&count<=total-offset,"Invalid composite range");
        Bytes out;out.reserve(count);
        if(offset<prefix.size()){
            size_t n=size_t(std::min<uint64_t>(count,prefix.size()-offset));
            out.insert(out.end(),prefix.begin()+offset,prefix.begin()+offset+n);offset+=n;count-=n;
        }
        if(count)out.insert(out.end(),decoded.begin()+offset-prefix.size(),decoded.begin()+offset-prefix.size()+count);
        return out;
    }
};
