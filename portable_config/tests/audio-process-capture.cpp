// Test-only WASAPI process loopback: captures ONLY the supplied isolated player.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <propidl.h>
#include <atomic>
#include <fstream>
#include <filesystem>
#include <iostream>
#include <vector>
#include <stdexcept>

static void check(HRESULT hr){if(FAILED(hr))throw std::runtime_error("WASAPI HRESULT "+std::to_string(static_cast<unsigned long>(hr)));}
struct Activation {int type;DWORD pid;int mode;};
struct Completion final:IActivateAudioInterfaceCompletionHandler {
    std::atomic<ULONG> refs{1};HANDLE done=CreateEventW(nullptr,FALSE,FALSE,nullptr);
    HRESULT result=E_PENDING;IAudioClient* client=nullptr;
    ~Completion(){if(client)client->Release();CloseHandle(done);}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id,void** p)override{
        *p=nullptr;
        if(id==__uuidof(IUnknown)||id==__uuidof(IActivateAudioInterfaceCompletionHandler)||id==__uuidof(IAgileObject)){
            *p=static_cast<IActivateAudioInterfaceCompletionHandler*>(this);AddRef();return S_OK;
        }return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef()override{return ++refs;}
    ULONG STDMETHODCALLTYPE Release()override{auto n=--refs;if(!n)delete this;return n;}
    HRESULT STDMETHODCALLTYPE ActivateCompleted(IActivateAudioInterfaceAsyncOperation* operation)override{
        IUnknown* object=nullptr;
        HRESULT hr=operation->GetActivateResult(&result,&object);
        if(FAILED(hr))result=hr;
        if(SUCCEEDED(result)&&object)result=object->QueryInterface(__uuidof(IAudioClient),reinterpret_cast<void**>(&client));
        if(object)object->Release();
        SetEvent(done);return S_OK;
    }
};
int wmain(int argc,wchar_t** argv){
    if(argc!=4)return 2;
    try{
        check(CoInitializeEx(nullptr,COINIT_MULTITHREADED));
        using Activate=HRESULT(WINAPI*)(LPCWSTR,REFIID,PROPVARIANT*,IActivateAudioInterfaceCompletionHandler*,IActivateAudioInterfaceAsyncOperation**);
        auto activate=reinterpret_cast<Activate>(GetProcAddress(LoadLibraryW(L"Mmdevapi.dll"),"ActivateAudioInterfaceAsync"));
        if(!activate)throw std::runtime_error("Process loopback is unavailable");
        Activation config{1,static_cast<DWORD>(std::stoul(argv[1])),0};
        PROPVARIANT params{};params.vt=VT_BLOB;params.blob.cbSize=sizeof(config);params.blob.pBlobData=reinterpret_cast<BYTE*>(&config);
        auto completion=new Completion;IActivateAudioInterfaceAsyncOperation* operation=nullptr;
        check(activate(L"VAD\\Process_Loopback",__uuidof(IAudioClient),&params,completion,&operation));
        if(WaitForSingleObject(completion->done,10000)!=WAIT_OBJECT_0)throw std::runtime_error("Loopback activation timed out");
        check(completion->result);operation->Release();auto client=completion->client;
        WAVEFORMATEX format{};format.wFormatTag=WAVE_FORMAT_IEEE_FLOAT;format.nChannels=2;format.nSamplesPerSec=48000;
        format.wBitsPerSample=32;format.nBlockAlign=8;format.nAvgBytesPerSec=384000;
        check(client->Initialize(AUDCLNT_SHAREMODE_SHARED,AUDCLNT_STREAMFLAGS_LOOPBACK|AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
                                 200000,0,&format,nullptr));
        HANDLE event=CreateEventW(nullptr,FALSE,FALSE,nullptr);check(client->SetEventHandle(event));
        IAudioCaptureClient* capture=nullptr;check(client->GetService(__uuidof(IAudioCaptureClient),reinterpret_cast<void**>(&capture)));
        std::ofstream output(std::filesystem::path(argv[3]),std::ios::binary);
        if(!output)throw std::runtime_error("Cannot create capture file");
        check(client->Start());std::cout<<"READY\n"<<std::flush;
        auto end=GetTickCount64()+static_cast<ULONGLONG>(std::stod(argv[2])*1000);
        uint64_t frames=0,discontinuities=0,silent=0,packets=0;
        while(GetTickCount64()<end){
            WaitForSingleObject(event,100);UINT32 count=0;check(capture->GetNextPacketSize(&count));
            while(count){
                BYTE* data=nullptr;DWORD flags=0;UINT64 position=0,qpc=0;
                check(capture->GetBuffer(&data,&count,&flags,&position,&qpc));
                if((flags&AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY)&&packets)++discontinuities;
                if(flags&AUDCLNT_BUFFERFLAGS_SILENT){std::vector<char> zeros(count*8);output.write(zeros.data(),zeros.size());silent+=count;}
                else output.write(reinterpret_cast<char*>(data),count*8);
                frames+=count;++packets;check(capture->ReleaseBuffer(count));check(capture->GetNextPacketSize(&count));
            }
        }
        client->Stop();capture->Release();CloseHandle(event);completion->Release();CoUninitialize();
        std::cout<<"{\"frames\":"<<frames<<",\"silent_frames\":"<<silent<<",\"discontinuities\":"<<discontinuities<<"}\n";
        return 0;
    }catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}
}
