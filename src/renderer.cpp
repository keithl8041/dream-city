#include "renderer.h"
#include <d3dcompiler.h>
#include <d3d11sdklayers.h>
#include <wincodec.h>
#include <algorithm>
#include <cmath>
#include <stdexcept>
#include "occluderVS.h"
#include "layoutCS.h"
#include "structureCS.h"
#include "trafficCS.h"
#include "groundCS.h"
#include "effectsCS.h"
#include "detailCS.h"
#include "lifeCS.h"
#include "fullVS.h"
#include "resolvePS.h"
#include "mistPS.h"
#include "feedbackPS.h"
#include "downPS.h"
#include "upPS.h"
#include "finalPS.h"
#include "wallPS.h"
#include "idPS.h"
#include "reliefVS.h"
#include "reliefCS.h"

namespace {
constexpr double kPitch = 96, kWrap = 1800, kNoiseWrap = 96 * 128;
constexpr double kRange = 2150;         // metres
constexpr double kMotesPerPixel = 6.0;
constexpr double kDetailPerPixel = 3.0, kDetailNear = 450, kDetailFar = 850;     // distances as in detail.hlsl
constexpr double kLifePerPixel = 1.6;     // people and small machinery
constexpr double kEnergy = 4900;        // total light per block
constexpr double kMegaGain = 5;         // landmark buildings get this many times the motes
constexpr uint32_t kGroup[6] = {512, 128, 128, 128, 128, 128}, kMaxGroups = 65535;     // motes per job, by kind
constexpr uint32_t kSlots = 64;         // parts per block
constexpr double kTargetMs = 6.5;
constexpr float kNear = 8;

struct FrameCB {
    F4 right, up, fwd, pos, pRight, pUp, pFwd, pPos;
    int32_t camCell[2]; uint32_t seed, frame;
    float res[2], wrap[2];
    float swell, dt, intro, focal, keep, hue, low, pad;
    F4 pal[8], traffic[8], signal, trains[8];
};
static_assert(sizeof(FrameCB) % 16 == 0);

void check(HRESULT hr, const char* what) {
    if (FAILED(hr)) { char m[160]; sprintf_s(m, "%s failed (0x%08lX)", what, (unsigned long)hr); throw std::runtime_error(m); }
}
F4 f4(const V3& v, double w = 0) { return {(float)v.x, (float)v.y, (float)v.z, (float)w}; }
double wrap(double x, double m) { x = std::fmod(x, m); return x < 0 ? x + m : x; }
double dot(const V3& a, const V3& b) { return a.x * b.x + a.y * b.y + a.z * b.z; }

struct ShaderDef { const wchar_t* file; const char* entry; const char* profile; const BYTE* code; size_t size; };
#define S(n, f, e, p) {L##f ".hlsl", e, p, g_##n, sizeof(g_##n)}
const ShaderDef kShaders[] = {      // keep in step with CMakeLists.txt
    S(occluderVS, "occluder", "main", "vs_5_0"), S(fullVS, "final", "FullVS", "vs_5_0"), S(layoutCS, "layout", "main", "cs_5_0"),
    S(structureCS, "structure", "main", "cs_5_0"), S(trafficCS, "traffic", "main", "cs_5_0"), S(groundCS, "ground", "main", "cs_5_0"), S(effectsCS, "effects", "main", "cs_5_0"),
    S(detailCS, "detail", "main", "cs_5_0"), S(lifeCS, "life", "main", "cs_5_0"),
    S(resolvePS, "final", "ResolvePS", "ps_5_0"), S(mistPS, "mist", "main", "ps_5_0"), S(feedbackPS, "feedback", "main", "ps_5_0"),
    S(downPS, "bloom", "DownPS", "ps_5_0"), S(upPS, "bloom", "UpPS", "ps_5_0"), S(finalPS, "final", "main", "ps_5_0"),
    S(wallPS, "wall", "main", "ps_5_0"), S(idPS, "occluder", "IdPS", "ps_5_0"),
    S(reliefVS, "relief", "main", "vs_5_0"), S(reliefCS, "relief", "ListCS", "cs_5_0")};
constexpr int kShaderCount = (int)std::size(kShaders), kFirstPS = 9;
}

bool parkCell(int x, int z, uint32_t seed) { return (pcg3((uint32_t)x, (uint32_t)z, seed + 7919u).z >> 8) / 16777216.0 < 0.045; }
int megaAt(int x, int z, uint32_t seed, float clear) {
    U3 v = pcg3((uint32_t)(x >> 2), (uint32_t)(z >> 2), seed + 324679u);
    if ((x & 3) != (int)(v.x >> 8 & 3) || (z & 3) != (int)(v.y >> 8 & 3) || (v.z >> 8 & 255) >= 225 || (x & 63) == 32 || (x & 63) == 33) return -1;
    int r = (v.z >> 16) % 100, t = r < 4 ? 7 : r < 14 ? 9 : (r - 14) % 9 < 7 ? (r - 14) % 9 : (r - 14) % 9 == 7 ? 8 : 10;
    bool bank = (x & 63) == 31 || (x & 63) == 34, rare = r >= 96 && r < 99;
    if (clear <= (!bank && !rare && t == 2 ? 122.0f : 87.0f)) return -1;
    return bank && (v.x >> 16) % 10 < 8 ? 11 : rare && !bank ? 12 + r - 96 : t;
}

Renderer::Renderer(HWND hwnd, int w, int h, uint32_t seed, Options opt)
    : hwnd_(hwnd), w_(std::max(w, 16)), h_(std::max(h, 16)), seed_(seed), opt_(opt), q_(opt.quality) {
    Com<IDXGIFactory6> fac;
    check(CreateDXGIFactory2(0, IID_PPV_ARGS(&fac)), "CreateDXGIFactory2");
    Com<IDXGIAdapter1> ad;      // the discrete GPU, not the one built into the CPU
    check(fac->EnumAdapterByGpuPreference(0, DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE, IID_PPV_ARGS(&ad)), "EnumAdapter");
    D3D_FEATURE_LEVEL fl = D3D_FEATURE_LEVEL_11_0;
    check(D3D11CreateDevice(ad.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr, opt.debug ? D3D11_CREATE_DEVICE_DEBUG : 0, &fl, 1,
                            D3D11_SDK_VERSION, &dev_, nullptr, &ctx_), "D3D11CreateDevice");
    if (hwnd) {
        DXGI_SWAP_CHAIN_DESC1 d{};
        d.Width = w_; d.Height = h_; d.Format = DXGI_FORMAT_R8G8B8A8_UNORM; d.SampleDesc.Count = 1;
        d.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT; d.BufferCount = 3; d.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
        d.Scaling = DXGI_SCALING_STRETCH;
        Com<IDXGISwapChain1> sc;
        check(fac->CreateSwapChainForHwnd(dev_.Get(), hwnd, &d, nullptr, nullptr, &sc), "CreateSwapChain");
        check(sc.As(&swap_), "IDXGISwapChain3");
        fac->MakeWindowAssociation(hwnd, DXGI_MWA_NO_ALT_ENTER | DXGI_MWA_NO_WINDOW_CHANGES);
        Com<IDXGIDevice1> dd; if (SUCCEEDED(dev_.As(&dd))) dd->SetMaximumFrameLatency(1);
    }

    const auto HDR = DXGI_FORMAT_R16G16B16A16_FLOAT;
    for (int i = 0; i < 3; i++) {
        int sh = i * 2, lw = (w_ + (1 << sh) - 1) >> sh, lh = (h_ + (1 << sh) - 1) >> sh;
        layer_[i] = makeTex(lw, lh, HDR);
        D3D11_BUFFER_DESC bd{(UINT)(lw * lh * 12), D3D11_USAGE_DEFAULT, D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_UNORDERED_ACCESS, 0, D3D11_RESOURCE_MISC_BUFFER_STRUCTURED, 4};
        check(dev_->CreateBuffer(&bd, nullptr, &layerBuf_[i].b), "layer buffer");
        check(dev_->CreateShaderResourceView(layerBuf_[i].b.Get(), nullptr, &layerBuf_[i].srv), "layer srv");
        check(dev_->CreateUnorderedAccessView(layerBuf_[i].b.Get(), nullptr, &layerBuf_[i].uav), "layer uav");
    }
    mist_ = makeTex((w_ + 3) / 4, (h_ + 3) / 4, HDR);
    for (auto& t : hist_) t = makeTex(w_, h_, HDR);
    for (int i = 0; i < 6; i++) down_[i] = makeTex(std::max(w_ >> (i + 1), 1), std::max(h_ >> (i + 1), 1), HDR);
    for (int i = 0; i < 5; i++) up_[i] = makeTex(down_[i].w, down_[i].h, HDR);
    out_ = makeTex(w_, h_, DXGI_FORMAT_R8G8B8A8_UNORM);

    ids_ = makeTex(w_, h_, DXGI_FORMAT_R32_UINT);
    D3D11_BLEND_DESC ab{}; auto& rt = ab.RenderTarget[0]; rt.BlendEnable = TRUE; rt.SrcBlend = rt.DestBlend = rt.SrcBlendAlpha = rt.DestBlendAlpha = D3D11_BLEND_ONE;
    rt.BlendOp = rt.BlendOpAlpha = D3D11_BLEND_OP_ADD; rt.RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    check(dev_->CreateBlendState(&ab, &add_), "blend state");
    D3D11_TEXTURE2D_DESC td{(UINT)w_, (UINT)h_, 1, 1, DXGI_FORMAT_R32_TYPELESS, {1, 0}, D3D11_USAGE_DEFAULT, D3D11_BIND_DEPTH_STENCIL | D3D11_BIND_SHADER_RESOURCE, 0, 0};
    Com<ID3D11Texture2D> dt; check(dev_->CreateTexture2D(&td, nullptr, &dt), "depth");
    D3D11_DEPTH_STENCIL_VIEW_DESC dv{DXGI_FORMAT_D32_FLOAT, D3D11_DSV_DIMENSION_TEXTURE2D, 0, {}};
    check(dev_->CreateDepthStencilView(dt.Get(), &dv, &dsv_), "dsv");
    D3D11_SHADER_RESOURCE_VIEW_DESC sv{}; sv.Format = DXGI_FORMAT_R32_FLOAT; sv.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D; sv.Texture2D.MipLevels = 1;
    check(dev_->CreateShaderResourceView(dt.Get(), &sv, &occSrv_), "depth srv");

    D3D11_DEPTH_STENCIL_DESC dd{}; dd.DepthEnable = TRUE; dd.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ALL; dd.DepthFunc = D3D11_COMPARISON_GREATER;
    check(dev_->CreateDepthStencilState(&dd, &dsOn_), "depth state");
    D3D11_RASTERIZER_DESC rd{}; rd.FillMode = D3D11_FILL_SOLID; rd.CullMode = D3D11_CULL_NONE; rd.DepthClipEnable = TRUE;
    check(dev_->CreateRasterizerState(&rd, &raster_), "raster state");
    D3D11_SAMPLER_DESC sd{}; sd.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR; sd.AddressU = sd.AddressV = sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP; sd.MaxLOD = D3D11_FLOAT32_MAX;
    check(dev_->CreateSamplerState(&sd, &lin_), "sampler");
    D3D11_BUFFER_DESC cb{sizeof(FrameCB), D3D11_USAGE_DEFAULT, D3D11_BIND_CONSTANT_BUFFER, 0, 0, 0};
    check(dev_->CreateBuffer(&cb, nullptr, &cbFrame_), "cbuffer");
    cb.ByteWidth = 16; check(dev_->CreateBuffer(&cb, nullptr, &cbPass_), "cbuffer");
    for (auto& j : jobs_) makeDynamic(j, sizeof(Job), 16384);
    makeDynamic(cells_, sizeof(Cell), 1024);
    D3D11_BUFFER_DESC ad4{16, D3D11_USAGE_DEFAULT, D3D11_BIND_UNORDERED_ACCESS, 0, D3D11_RESOURCE_MISC_DRAWINDIRECT_ARGS, 0};
    check(dev_->CreateBuffer(&ad4, nullptr, &args_.b), "args");
    D3D11_UNORDERED_ACCESS_VIEW_DESC au{}; au.Format = DXGI_FORMAT_R32_UINT; au.ViewDimension = D3D11_UAV_DIMENSION_BUFFER; au.Buffer.NumElements = 4;
    check(dev_->CreateUnorderedAccessView(args_.b.Get(), &au, &args_.uav), "args uav");
    check(dev_->CreateBuffer(&ad4, nullptr, &pieceArgs_.b), "args"); check(dev_->CreateUnorderedAccessView(pieceArgs_.b.Get(), &au, &pieceArgs_.uav), "args uav");
    makeGpu(pieces_, 8, 1 << 18);
    for (auto& t : timers_) {
        D3D11_QUERY_DESC q{D3D11_QUERY_TIMESTAMP_DISJOINT, 0}; check(dev_->CreateQuery(&q, &t.dis), "query");
        q.Query = D3D11_QUERY_TIMESTAMP; check(dev_->CreateQuery(&q, &t.a), "query"); check(dev_->CreateQuery(&q, &t.b), "query");
        for (auto& m : t.m) check(dev_->CreateQuery(&q, &m), "query");
    }
    std::string err;
    if (!reloadShaders(err)) throw std::runtime_error(err);
}

bool Renderer::reloadShaders(std::string& err) {
    static const D3D_SHADER_MACRO listing[] = {{"LISTING", "1"}, {nullptr, nullptr}};
    Com<ID3DBlob> blobs[kShaderCount]; const void* code[kShaderCount]; size_t size[kShaderCount];
    for (int i = 0; i < kShaderCount; i++) {
        code[i] = kShaders[i].code; size[i] = kShaders[i].size;
        if (!opt_.liveShaders) continue;
        // developer mode only, so the compiler is not a dependency of the real screensaver
        static auto compile = (decltype(&D3DCompileFromFile))(void*)GetProcAddress(LoadLibraryW(L"d3dcompiler_47.dll"), "D3DCompileFromFile");
        if (!compile) { err = "d3dcompiler_47.dll not available"; return false; }
        Com<ID3DBlob> e; std::wstring path = std::wstring(SHADER_DIR) + kShaders[i].file;
        if (FAILED(compile(path.c_str(), std::string(kShaders[i].entry) == "ListCS" ? listing : nullptr, D3D_COMPILE_STANDARD_FILE_INCLUDE, kShaders[i].entry, kShaders[i].profile, D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &blobs[i], &e))) {
            err = e ? std::string((const char*)e->GetBufferPointer()) : "shader file not found"; return false;
        }
        code[i] = blobs[i]->GetBufferPointer(); size[i] = blobs[i]->GetBufferSize();
    }
    check(dev_->CreateVertexShader(code[0], size[0], nullptr, occVS_.ReleaseAndGetAddressOf()), "VS");
    check(dev_->CreateVertexShader(code[1], size[1], nullptr, fullVS_.ReleaseAndGetAddressOf()), "VS");
    check(dev_->CreateComputeShader(code[2], size[2], nullptr, layoutCS_.ReleaseAndGetAddressOf()), "CS");
    for (int i = 0; i < Kinds; i++) check(dev_->CreateComputeShader(code[i + 3], size[i + 3], nullptr, moteCS_[i].ReleaseAndGetAddressOf()), "CS");
    Com<ID3D11PixelShader>* ps[] = {&resolvePS_, &mistPS_, &feedbackPS_, &downPS_, &upPS_, &finalPS_, &wallPS_, &idPS_};
    for (int i = 0; i < (int)std::size(ps); i++) check(dev_->CreatePixelShader(code[i + kFirstPS], size[i + kFirstPS], nullptr, ps[i]->ReleaseAndGetAddressOf()), "PS");
    const int last = kFirstPS + (int)std::size(ps);
    check(dev_->CreateVertexShader(code[last], size[last], nullptr, reliefVS_.ReleaseAndGetAddressOf()), "VS");
    check(dev_->CreateComputeShader(code[last + 1], size[last + 1], nullptr, reliefCS_.ReleaseAndGetAddressOf()), "CS");
    return true;
}

Renderer::Tex Renderer::makeTex(int w, int h, DXGI_FORMAT f) {
    Tex r; r.w = w; r.h = h;
    D3D11_TEXTURE2D_DESC d{(UINT)w, (UINT)h, 1, 1, f, {1, 0}, D3D11_USAGE_DEFAULT, D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE, 0, 0};
    check(dev_->CreateTexture2D(&d, nullptr, &r.t), "texture");
    check(dev_->CreateShaderResourceView(r.t.Get(), nullptr, &r.srv), "srv");
    check(dev_->CreateRenderTargetView(r.t.Get(), nullptr, &r.rtv), "rtv");
    const float z[4]{}; ctx_->ClearRenderTargetView(r.rtv.Get(), z);
    return r;
}
void Renderer::makeGpu(Buf& b, UINT stride, UINT count) {
    b = {}; b.cap = count;
    D3D11_BUFFER_DESC d{stride * count, D3D11_USAGE_DEFAULT, D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_UNORDERED_ACCESS, 0, D3D11_RESOURCE_MISC_BUFFER_STRUCTURED, stride};
    check(dev_->CreateBuffer(&d, nullptr, &b.b), "buffer");
    check(dev_->CreateShaderResourceView(b.b.Get(), nullptr, &b.srv), "buffer srv");
    check(dev_->CreateUnorderedAccessView(b.b.Get(), nullptr, &b.uav), "buffer uav");
}
void Renderer::makeDynamic(Buf& b, UINT stride, UINT count) {
    b = {}; b.cap = count;
    D3D11_BUFFER_DESC d{stride * count, D3D11_USAGE_DYNAMIC, D3D11_BIND_SHADER_RESOURCE, D3D11_CPU_ACCESS_WRITE, D3D11_RESOURCE_MISC_BUFFER_STRUCTURED, stride};
    check(dev_->CreateBuffer(&d, nullptr, &b.b), "buffer");
    check(dev_->CreateShaderResourceView(b.b.Get(), nullptr, &b.srv), "buffer srv");
}
template <class T> void Renderer::upload(Buf& b, const std::vector<T>& v) {
    if (v.empty()) return;
    if (v.size() > b.cap) makeDynamic(b, sizeof(T), (UINT)(v.size() * 3 / 2));
    D3D11_MAPPED_SUBRESOURCE m; check(ctx_->Map(b.b.Get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &m), "Map");
    memcpy(m.pData, v.data(), v.size() * sizeof(T)); ctx_->Unmap(b.b.Get(), 0);
}

// Visible blocks, and how many motes each deserves (proportional to its area on screen).
void Renderer::buildCells(const Scene& s, int camX, int camZ) {
    cellList_.clear(); seen_.clear(); weight_.clear(); mega_.clear(); detail_.clear(); life_.clear(); for (auto& j : jobList_) j.clear();
    double tanV = kTanHalfV, tanH = tanV * w_ / h_;
    double lenH = std::sqrt(1 + tanH * tanH), lenV = std::sqrt(1 + tanV * tanV), total = 0, detailTotal = 0, lifeTotal = 0;
    int R = (int)(kRange / kPitch) + 1;
    for (int dx = -3; dx <= R; dx++) {
        double zLo = 1e18, zHi = -1e18, yLo = 1e18;
        for (int i = 0; i <= 4; i++) { double z, y; flightPath(seed_, (camX + dx + i * 0.25) * kPitch, z, y); zLo = std::min(zLo, z); zHi = std::max(zHi, z); yLo = std::min(yLo, y); }
        for (int dz = -R; dz <= R; dz++) {
            double oz = (camZ + dz) * kPitch;
            Cell c{camX + dx, camZ + dz, {(float)(zLo - oz), (float)(zHi - oz), (float)yLo}, 0};
            bool mega = megaAt(c.x, c.z, seed_, std::max(0.0f, std::max(c.path[0] - 48, 48 - c.path[1]))) >= 0;
            V3 v{(c.x + 0.5) * kPitch - s.pos.x, 0, (c.z + 0.5) * kPitch - s.pos.z};
            double flat = std::hypot(v.x, v.z);
            if (flat > kRange) continue;
            double r = std::max(v.x, 0.0), rad = (mega ? 150 : 100) + 75 * s.swell; bool seen = false;
            for (double y = 20; y < (mega ? 500 : 400) && !seen; y += 70) {     // any storey in view keeps the block
                v.y = y - s.pos.y + s.swell * r * r * 0.00005;                  // mirrors bend() in common.hlsli
                double z = dot(v, s.fwd);
                seen = z > -rad && (std::fabs(dot(v, s.right)) - z * tanH) / lenH < rad && (std::fabs(dot(v, s.up)) - z * tanV) / lenV < rad;
            }
            if (!seen) continue;
            v.y = (mega ? 200 : 75) - s.pos.y;
            double d = std::max(std::sqrt(dot(v, v)), 130 - 60 * s.low);
            double wt = (mega ? kMegaGain : 1) / (d * d) * (1 - 0.9 * std::clamp((flat - 1500) / 650, 0.0, 1.0));
            total += wt;
            double near_ = std::clamp((kDetailFar + 90 - std::sqrt(dot(v, v))) / (kDetailFar - kDetailNear), 0.0, 1.0);
            bool built = (c.x & 63) != 32 && (c.x & 63) != 33 && (mega || !parkCell(c.x, c.z, seed_));
            double dw = built ? (mega ? 3 : 1) * near_ / (d * d) : 0; detailTotal += dw;
            bool park = !mega && parkCell(c.x, c.z, seed_), wet = (c.x & 63) == 32 || (c.x & 63) == 33; double away = std::sqrt(dot(v, v));
            double lw = wet ? 0 : (park ? 3 : 1) * std::clamp(((park ? 1150 : 760) - away) / 300, 0.0, 1.0) / (d * d); lifeTotal += lw;
            seen_.push_back({flat, wt, dw, lw, c, mega});
        }
    }
    std::sort(seen_.begin(), seen_.end(), [](const Seen& a, const Seen& b) { return a.flat < b.flat; });
    nearCells_ = 0;
    for (auto& v : seen_) { cellList_.push_back(v.c); weight_.push_back(v.weight); detail_.push_back(v.detail); life_.push_back(v.life); mega_.push_back(v.mega); nearCells_ += v.flat < 290 + 70; }
    double budget = std::max((double)w_ * h_, 1.5e5) * kMotesPerPixel * q_;
    double detailBudget = std::max((double)w_ * h_, 1.5e5) * kDetailPerPixel * q_;
    double lifeBudget = std::max((double)w_ * h_, 1.5e5) * kLifePerPixel * q_;
    motes_ = 0;
    // what share of a block's light goes to each kind: buildings, traffic, ground, effects. The shaders rely on these.
    static const double kCity[4] = {.62, .12, .135, .125}, kPark[4] = {0, .12, .835, .045}, kRiver[4] = {0, .12, .855, .025};
    for (size_t i = 0; i < cellList_.size(); i++) {
        const Cell& c = cellList_[i]; bool river = (c.x & 63) == 32 || (c.x & 63) == 33;
        const double* share = river ? kRiver : !mega_[i] && parkCell(c.x, c.z, seed_) ? kPark : kCity;
        for (int k = 0; k < Detail; k++) {
            if (share[k] == 0) continue;
            uint32_t g = std::max(1u, (uint32_t)(budget * weight_[i] * share[k] / total / kGroup[k] + 0.5));
            float e = (float)(kEnergy * share[k] / (g * (double)kGroup[k]));
            for (uint32_t n = 0; n < g && jobList_[k].size() < kMaxGroups; n++) jobList_[k].push_back({(uint32_t)i, n * kGroup[k], e, 0});
            motes_ += g * kGroup[k];
        }
        if (detail_[i] > 0) {
            uint32_t g = std::max(1u, (uint32_t)(detailBudget * detail_[i] / detailTotal / kGroup[Detail] + 0.5));
            float e = (float)(kEnergy * 0.3 / (g * (double)kGroup[Detail]));
            for (uint32_t n = 0; n < g && jobList_[Detail].size() < kMaxGroups; n++) jobList_[Detail].push_back({(uint32_t)i, n * kGroup[Detail], e, 0});
            motes_ += g * kGroup[Detail];
        }
        if (life_[i] > 0) {
            uint32_t g = std::max(1u, (uint32_t)(lifeBudget * life_[i] / lifeTotal / kGroup[Life] + 0.5));
            float e = (float)(kEnergy * 0.3 / (g * (double)kGroup[Life]));
            for (uint32_t n = 0; n < g && jobList_[Life].size() < kMaxGroups; n++) jobList_[Life].push_back({(uint32_t)i, n * kGroup[Life], e, 0});
            motes_ += g * kGroup[Life];
        }
    }
}

void Renderer::pass(int sw, int sh, int dw, int dh) {
    float v[4]{(float)sw, (float)sh, (float)dw, (float)dh};
    ctx_->UpdateSubresource(cbPass_.Get(), 0, nullptr, v, 0, 0);
}
void Renderer::draw(const Tex& dst, ID3D11PixelShader* ps, std::initializer_list<ID3D11ShaderResourceView*> srvs, int sw, int sh) {
    pass(sw, sh, dst.w, dst.h);
    ID3D11ShaderResourceView* none[8]{};
    ctx_->PSSetShaderResources(0, 8, none);
    ctx_->OMSetRenderTargets(1, dst.rtv.GetAddressOf(), nullptr);
    D3D11_VIEWPORT vp{0, 0, (float)dst.w, (float)dst.h, 0, 1}; ctx_->RSSetViewports(1, &vp);
    ctx_->PSSetShaderResources(0, (UINT)srvs.size(), srvs.begin());
    ctx_->VSSetShader(fullVS_.Get(), nullptr, 0); ctx_->PSSetShader(ps, nullptr, 0);
    ctx_->Draw(3, 0);
}

void Renderer::readTimers() {
    for (auto& t : timers_) {
        D3D11_QUERY_DATA_TIMESTAMP_DISJOINT d; UINT64 a, b;
        if (!t.live || ctx_->GetData(t.dis.Get(), &d, sizeof d, D3D11_ASYNC_GETDATA_DONOTFLUSH) != S_OK) continue;
        if (ctx_->GetData(t.a.Get(), &a, 8, 0) != S_OK || ctx_->GetData(t.b.Get(), &b, 8, 0) != S_OK) continue;
        UINT64 m0, m1;
        if (ctx_->GetData(t.m[0].Get(), &m0, 8, 0) != S_OK || ctx_->GetData(t.m[1].Get(), &m1, 8, 0) != S_OK) continue;
        t.live = false;
        if (d.Disjoint) continue;
        double ms = (b - a) * 1000.0 / d.Frequency;
        const double st[3] = {double(m0 - a), double(m1 - m0), double(b - m1)};
        for (int i = 0; i < 3; i++) stage_[i] += (st[i] * 1000 / d.Frequency - stage_[i]) * 0.05;
        gpuMs_ = gpuMs_ == 0 ? ms : gpuMs_ + (ms - gpuMs_) * 0.05;
        // steer the mote count slowly; brightness per mote compensates, so it is not visible
        if (opt_.autoQuality && frame_ > 30) q_ = std::clamp(q_ * (1 + 0.004 * std::clamp(kTargetMs / gpuMs_ - 1, -1.0, 0.5)), 0.12, 1.6);
    }
}

void Renderer::frame(double t, double dt, double intro) {
    readTimers();
    Timer* tm = nullptr;
    for (auto& q : timers_) if (!q.live) { tm = &q; break; }
    if (tm) { ctx_->Begin(tm->dis.Get()); ctx_->End(tm->a.Get()); }

    Scene s = look ? *look : direct(seed_, t);
    if (!hasPrev_) { prev_ = s; hasPrev_ = true; }
    int cx = (int)std::floor(s.pos.x / kPitch), cz = (int)std::floor(s.pos.z / kPitch);
    double ox = cx * kPitch, oz = cz * kPitch;
    buildCells(s, cx, cz);
    for (int i = 0; i < Kinds; i++) upload(jobs_[i], jobList_[i]);
    upload(cells_, cellList_);
    UINT slotsNeeded = (UINT)cellList_.size() * kSlots;
    if (slotsNeeded > parts_.cap) { UINT n = std::max(slotsNeeded * 5 / 4, 768 * kSlots); makeGpu(parts_, 96, n); makeGpu(cdf_, 16, n); makeGpu(occluders_, 4, n); }

    FrameCB c{};
    double tanV = kTanHalfV, tanH = tanV * w_ / h_;
    c.right = f4(s.right, tanH); c.up = f4(s.up, tanV); c.fwd = f4(s.fwd, kNear);
    c.pos = {(float)(s.pos.x - ox), (float)s.pos.y, (float)(s.pos.z - oz), (float)wrap(t, kWrap)};
    c.pRight = f4(prev_.right); c.pUp = f4(prev_.up); c.pFwd = f4(prev_.fwd);
    c.pPos = {(float)(prev_.pos.x - ox), (float)prev_.pos.y, (float)(prev_.pos.z - oz), 0};
    c.camCell[0] = cx; c.camCell[1] = cz; c.seed = seed_; c.frame = frame_;
    c.res[0] = (float)w_; c.res[1] = (float)h_;
    c.wrap[0] = (float)wrap(ox, kNoiseWrap); c.wrap[1] = (float)wrap(oz, kNoiseWrap);
    c.swell = (float)s.swell; c.dt = (float)dt; c.intro = (float)intro; c.focal = (float)(h_ * 0.5 / tanV);
    // how long trails linger, as a time constant so it looks the same at any frame rate
    double tau = 0.045 * std::pow(0.7 / 0.045, s.swell);
    c.keep = (float)std::exp(-dt / tau); c.hue = (float)s.hueRate; c.low = (float)s.low;
    for (int i = 0; i < 8; i++) {
        c.pal[i] = s.pal[i];
        static const double kSpeed[4] = {24, 21, 18, 16};    // m/s
        double slots = wrap((i < 4 ? -1 : 1) * kSpeed[i & 3] * t / 16, 4096), whole = std::floor(slots);
        c.traffic[i] = {(float)whole, (float)(slots - whole), 0, 0};
    }
    auto slots = [&](double metresPerSec, double slot, float& whole, float& part) {
        double x = wrap(metresPerSec * t / slot, 4096), w = std::floor(x); whole = (float)w; part = (float)(x - w);
    };
    double half = t / 18;       // HALF in traffic.hlsl
    c.signal.x = (float)wrap(std::floor(half), 4096); c.signal.y = (float)((half - std::floor(half)) * 18);
    slots(4, 96, c.signal.z, c.signal.w);
    static const double kTrain[8] = {10, 16, 22, 30, 55, 85, 120, 160};     // m/s; each track runs at one of these
    for (int i = 0; i < 8; i++) slots(kTrain[i], 1536, c.trains[i].x, c.trains[i].y);
    ctx_->UpdateSubresource(cbFrame_.Get(), 0, nullptr, &c, 0, 0);

    ID3D11Buffer* cbs[] = {cbFrame_.Get(), cbPass_.Get()};
    ctx_->VSSetConstantBuffers(0, 2, cbs); ctx_->PSSetConstantBuffers(0, 2, cbs); ctx_->CSSetConstantBuffers(0, 2, cbs);
    ctx_->PSSetSamplers(0, 1, lin_.GetAddressOf());
    ctx_->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ctx_->RSSetState(raster_.Get());

    // 1. lay out the visible blocks, then draw what is solid into a depth buffer
    ID3D11ShaderResourceView* none[8]{}; ID3D11UnorderedAccessView* noUav[4]{};
    ctx_->PSSetShaderResources(0, 8, none); ctx_->VSSetShaderResources(0, 3, none);
    const UINT args0[4] = {132, 0, 0, 0}; ctx_->UpdateSubresource(args_.b.Get(), 0, nullptr, args0, 0, 0);
    ID3D11UnorderedAccessView* lay[4] = {parts_.uav.Get(), cdf_.uav.Get(), occluders_.uav.Get(), args_.uav.Get()};
    ctx_->CSSetShader(layoutCS_.Get(), nullptr, 0); ctx_->CSSetShaderResources(0, 1, cells_.srv.GetAddressOf());
    ctx_->CSSetUnorderedAccessViews(0, 4, lay, nullptr);
    ctx_->Dispatch((UINT)cellList_.size(), 1, 1);
    ctx_->CSSetUnorderedAccessViews(0, 4, noUav, nullptr);
    // and list the solid detail on nearby walls: the blocks are sorted nearest first
    const UINT args1[4] = {30, 0, 0, 0}; ctx_->UpdateSubresource(pieceArgs_.b.Get(), 0, nullptr, args1, 0, 0);
    ID3D11UnorderedAccessView* lst[2] = {pieces_.uav.Get(), pieceArgs_.uav.Get()}; ID3D11ShaderResourceView* src[2] = {cells_.srv.Get(), parts_.srv.Get()};
    ctx_->CSSetShader(reliefCS_.Get(), nullptr, 0); ctx_->CSSetShaderResources(0, 2, src); ctx_->CSSetUnorderedAccessViews(0, 2, lst, nullptr);
    if (nearCells_) ctx_->Dispatch(nearCells_ * kSlots, 4, 1);
    ctx_->CSSetUnorderedAccessViews(0, 2, noUav, nullptr); ctx_->CSSetShaderResources(0, 2, none);

    ctx_->ClearDepthStencilView(dsv_.Get(), D3D11_CLEAR_DEPTH, 0, 0);
    const float noId[4]{}; ctx_->ClearRenderTargetView(ids_.rtv.Get(), noId);
    ctx_->OMSetRenderTargets(1, ids_.rtv.GetAddressOf(), dsv_.Get()); ctx_->OMSetDepthStencilState(dsOn_.Get(), 0);
    D3D11_VIEWPORT vp{0, 0, (float)w_, (float)h_, 0, 1}; ctx_->RSSetViewports(1, &vp);
    ctx_->VSSetShader(occVS_.Get(), nullptr, 0); ctx_->PSSetShader(idPS_.Get(), nullptr, 0);
    ID3D11ShaderResourceView* vs[3] = {cells_.srv.Get(), parts_.srv.Get(), occluders_.srv.Get()};
    ctx_->VSSetShaderResources(0, 3, vs);
    ctx_->DrawInstancedIndirect(args_.b.Get(), 0);
    vs[2] = pieces_.srv.Get(); ctx_->VSSetShaderResources(0, 3, vs); ctx_->VSSetShader(reliefVS_.Get(), nullptr, 0);
    ctx_->DrawInstancedIndirect(pieceArgs_.b.Get(), 0);
    ctx_->OMSetRenderTargets(0, nullptr, nullptr); ctx_->OMSetDepthStencilState(nullptr, 0);

    if (tm) ctx_->End(tm->m[0].Get());

    // 2. motes
    const UINT zero[4]{};
    for (auto& b : layerBuf_) ctx_->ClearUnorderedAccessViewUint(b.uav.Get(), zero);
    ID3D11UnorderedAccessView* uavs[3] = {layerBuf_[0].uav.Get(), layerBuf_[1].uav.Get(), layerBuf_[2].uav.Get()};
    ctx_->CSSetUnorderedAccessViews(0, 3, uavs, nullptr);
    for (int i = 0; i < Kinds; i++) {
        if (jobList_[i].empty()) continue;
        ID3D11ShaderResourceView* in[5] = {jobs_[i].srv.Get(), occSrv_.Get(), cells_.srv.Get(), parts_.srv.Get(), cdf_.srv.Get()};
        ctx_->CSSetShader(moteCS_[i].Get(), nullptr, 0); ctx_->CSSetShaderResources(0, 5, in);
        ctx_->Dispatch((UINT)jobList_[i].size(), 1, 1);
    }
    ctx_->CSSetUnorderedAccessViews(0, 3, noUav, nullptr); ctx_->CSSetShaderResources(0, 5, none);
    for (int i = 0; i < 3; i++) draw(layer_[i], resolvePS_.Get(), {layerBuf_[i].srv.Get()});
    // close walls go straight on top
    ctx_->OMSetBlendState(add_.Get(), nullptr, ~0u);
    draw(layer_[0], wallPS_.Get(), {occSrv_.Get(), ids_.srv.Get(), cells_.srv.Get(), parts_.srv.Get()});
    ctx_->OMSetBlendState(nullptr, nullptr, ~0u);

    if (tm) ctx_->End(tm->m[1].Get());

    // 3. mist, 4. dream feedback
    draw(mist_, mistPS_.Get(), {occSrv_.Get(), up_[2].srv.Get()});
    Tex &cur = hist_[frame_ & 1], &old = hist_[~frame_ & 1];
    draw(cur, feedbackPS_.Get(), {layer_[0].srv.Get(), layer_[1].srv.Get(), layer_[2].srv.Get(), mist_.srv.Get(), old.srv.Get(), occSrv_.Get()});

    // 5. bloom and finish
    for (int i = 0; i < 6; i++) { Tex& src = i ? down_[i - 1] : cur; draw(down_[i], downPS_.Get(), {src.srv.Get()}, src.w, src.h); }
    for (int i = 4; i >= 0; i--) { Tex& low = i == 4 ? down_[5] : up_[i + 1]; draw(up_[i], upPS_.Get(), {down_[i].srv.Get(), low.srv.Get()}, low.w, low.h); }
    draw(out_, finalPS_.Get(), {cur.srv.Get(), up_[0].srv.Get()});
    ctx_->OMSetRenderTargets(0, nullptr, nullptr);

    if (tm) { ctx_->End(tm->b.Get()); ctx_->End(tm->dis.Get()); tm->live = true; }
    ctx_->Flush();      // keep the vsync wait for the back buffer out of the timed batch
    prev_ = s; frame_++;
}

bool Renderer::present() {
    Com<ID3D11Texture2D> bb;
    if (FAILED(swap_->GetBuffer(0, IID_PPV_ARGS(&bb)))) return false;
    ctx_->CopyResource(bb.Get(), out_.t.Get());
    HRESULT hr = swap_->Present(1, 0);
    if (hr == DXGI_STATUS_OCCLUDED) Sleep(50);
    return SUCCEEDED(hr);
}

void Renderer::savePng(const wchar_t* path) {
    D3D11_TEXTURE2D_DESC d; out_.t->GetDesc(&d);
    d.Usage = D3D11_USAGE_STAGING; d.BindFlags = 0; d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    Com<ID3D11Texture2D> st; check(dev_->CreateTexture2D(&d, nullptr, &st), "staging");
    ctx_->CopyResource(st.Get(), out_.t.Get());
    D3D11_MAPPED_SUBRESOURCE m; check(ctx_->Map(st.Get(), 0, D3D11_MAP_READ, 0, &m), "Map");
    std::vector<BYTE> px(w_ * h_ * 3);
    for (int y = 0; y < h_; y++) for (int x = 0; x < w_; x++) {
        const BYTE* s = (const BYTE*)m.pData + y * m.RowPitch + x * 4; BYTE* o = &px[(y * w_ + x) * 3];
        o[0] = s[2]; o[1] = s[1]; o[2] = s[0];
    }
    ctx_->Unmap(st.Get(), 0);
    Com<IWICImagingFactory> f; check(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&f)), "WIC");
    Com<IWICStream> os; check(f->CreateStream(&os), "stream"); check(os->InitializeFromFilename(path, GENERIC_WRITE), "open png");
    Com<IWICBitmapEncoder> e; check(f->CreateEncoder(GUID_ContainerFormatPng, nullptr, &e), "encoder"); check(e->Initialize(os.Get(), WICBitmapEncoderNoCache), "encoder");
    Com<IWICBitmapFrameEncode> fr; check(e->CreateNewFrame(&fr, nullptr), "frame"); check(fr->Initialize(nullptr), "frame");
    check(fr->SetSize(w_, h_), "size"); WICPixelFormatGUID pf = GUID_WICPixelFormat24bppBGR; check(fr->SetPixelFormat(&pf), "format");
    check(fr->WritePixels(h_, w_ * 3, (UINT)px.size(), px.data()), "pixels"); check(fr->Commit(), "commit"); check(e->Commit(), "commit");
}

double Renderer::clearance() {
    D3D11_BUFFER_DESC d; parts_.b->GetDesc(&d); d.Usage = D3D11_USAGE_STAGING; d.BindFlags = 0; d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    Com<ID3D11Buffer> st; check(dev_->CreateBuffer(&d, nullptr, &st), "staging"); ctx_->CopyResource(st.Get(), parts_.b.Get());
    D3D11_MAPPED_SUBRESOURCE m; check(ctx_->Map(st.Get(), 0, D3D11_MAP_READ, 0, &m), "Map");
    double best = 1e9;
    for (size_t i = 0; i < cellList_.size(); i++) {
        double cx = prev_.pos.x - cellList_[i].x * kPitch, cz = prev_.pos.z - cellList_[i].z * kPitch;
        if (std::hypot(cx - 48, cz - 48) > 250) continue;
        for (uint32_t k = 0; k < kSlots; k++) {
            const float* p = (const float*)m.pData + (i * kSlots + k) * 24;      // PartRec: c taper, h top, ax, az, rnd, flags
            uint32_t f; memcpy(&f, p + 20, 4); if (!(f & 2) || p[5] <= 0) continue;
            double x = cx - p[0], y = prev_.pos.y - p[1], z = cz - p[2], g = std::max(1.0f, p[3]), q[3];
            const float *ax = p + 8, *az = p + 12; double uy[3] = {az[1] * ax[2] - az[2] * ax[1], az[2] * ax[0] - az[0] * ax[2], az[0] * ax[1] - az[1] * ax[0]};
            q[0] = std::max(std::fabs(x * ax[0] + y * ax[1] + z * ax[2]) - p[4] * g, 0.0);
            q[1] = std::max(std::fabs(x * uy[0] + y * uy[1] + z * uy[2]) - p[5], 0.0);
            q[2] = std::max(std::fabs(x * az[0] + y * az[1] + z * az[2]) - p[6] * g, 0.0);
            best = std::min(best, std::sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2]));
        }
    }
    ctx_->Unmap(st.Get(), 0);
    return best;
}

std::string Renderer::debugMessages() {
    Com<ID3D11InfoQueue> q; std::string out;
    if (FAILED(dev_.As(&q))) return out;
    for (UINT64 i = 0; i < q->GetNumStoredMessages(); i++) {
        SIZE_T n = 0; q->GetMessage(i, nullptr, &n); std::vector<char> b(n);
        auto* m = (D3D11_MESSAGE*)b.data();
        if (SUCCEEDED(q->GetMessage(i, m, &n)) && m->Severity <= D3D11_MESSAGE_SEVERITY_WARNING) out += std::string(m->pDescription) + "\n";
    }
    return out;
}
