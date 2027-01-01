#pragma once
#include "director.h"
#include <windows.h>
#include <d3d11_1.h>
#include <dxgi1_6.h>
#include <wrl/client.h>
#include <string>
#include <vector>

template <class T> using Com = Microsoft::WRL::ComPtr<T>;

struct Options {
    bool debug = false;         // D3D debug layer
    bool liveShaders = false;   // compile from source, F5 to reload
    bool autoQuality = true;
    double quality = 1.0;
};

// The landmark in a block, or -1, given the block's distance from the flight path. Mirrors megaType() in common.hlsli.
int megaAt(int x, int z, uint32_t seed, float clear);
bool parkCell(int x, int z, uint32_t seed);

class Renderer {
public:
    const Scene* look = nullptr;            // replaces the flight, for inspecting things
    // hwnd may be null for offscreen rendering. Throws std::runtime_error on failure.
    Renderer(HWND hwnd, int w, int h, uint32_t seed, Options opt);
    void frame(double t, double dt, double intro);
    void sync() { ctx_->Flush(); }          // offscreen only
    bool present();                         // false when the device is lost
    void savePng(const wchar_t* path);
    bool reloadShaders(std::string& err);
    std::string debugMessages();
    double clearance();                     // metres from the camera to the nearest solid wall (slow, for testing)
    double gpuMs() const { return gpuMs_; }
    const double* stageMs() const { return stage_; }   // occluders, motes, everything after
    double quality() const { return q_; }
    uint32_t motes() const { return motes_; }

private:
    struct Tex { Com<ID3D11Texture2D> t; Com<ID3D11ShaderResourceView> srv; Com<ID3D11RenderTargetView> rtv; int w = 0, h = 0; };
    struct Buf { Com<ID3D11Buffer> b; Com<ID3D11ShaderResourceView> srv; Com<ID3D11UnorderedAccessView> uav; UINT cap = 0; };
    struct Job { uint32_t cell, start; float energy; uint32_t pad; };
    struct Cell { int32_t x, z; float path[3]; uint32_t pad; };     // where the flight path crosses it: see common.hlsli
    enum Kind { Structure, Traffic, Ground, Effects, Detail, Life, Kinds };

    Tex makeTex(int w, int h, DXGI_FORMAT f);
    void makeGpu(Buf& b, UINT stride, UINT count);
    void makeDynamic(Buf& b, UINT stride, UINT count);
    template <class T> void upload(Buf& b, const std::vector<T>& v);
    void buildCells(const Scene& s, int camX, int camZ);
    void draw(const Tex& dst, ID3D11PixelShader* ps, std::initializer_list<ID3D11ShaderResourceView*> srvs, int sw = 0, int sh = 0);
    void pass(int sw, int sh, int dw, int dh);
    void readTimers();

    HWND hwnd_; int w_, h_; uint32_t seed_; Options opt_;
    Com<ID3D11Device> dev_; Com<ID3D11DeviceContext> ctx_; Com<IDXGISwapChain3> swap_;
    Com<ID3D11VertexShader> occVS_, reliefVS_, fullVS_;
    Com<ID3D11ComputeShader> layoutCS_, reliefCS_, moteCS_[Kinds];
    Com<ID3D11PixelShader> resolvePS_, mistPS_, feedbackPS_, downPS_, upPS_, finalPS_, wallPS_, idPS_;
    Com<ID3D11Buffer> cbFrame_, cbPass_;
    Com<ID3D11SamplerState> lin_;
    Com<ID3D11RasterizerState> raster_;
    Com<ID3D11DepthStencilState> dsOn_;
    Com<ID3D11DepthStencilView> dsv_; Com<ID3D11ShaderResourceView> occSrv_;
    Com<ID3D11BlendState> add_;
    Buf layerBuf_[3], jobs_[Kinds], cells_, parts_, cdf_, occluders_, args_, pieces_, pieceArgs_;
    Tex layer_[3], ids_, mist_, hist_[2], down_[6], up_[5], out_;
    std::vector<Job> jobList_[Kinds]; std::vector<Cell> cellList_; struct Seen { double flat, weight, detail, life; Cell c; bool mega; };
    std::vector<Seen> seen_; std::vector<double> weight_, detail_, life_; UINT nearCells_ = 0; std::vector<char> mega_;
    Scene prev_{}; bool hasPrev_ = false;
    uint32_t frame_ = 0, motes_ = 0;
    struct Timer { Com<ID3D11Query> dis, a, b, m[2]; bool live = false; } timers_[6];
    double gpuMs_ = 0, q_, stage_[3]{};
};
