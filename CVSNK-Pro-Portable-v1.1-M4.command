#!/bin/bash
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
export PYTHONDONTWRITEBYTECODE=1
BASE="/Volumes/M2Lenovo/DC_PORTS/CVSNK"
ENGINE="$BASE/Herramientas/dreamcomp/engine"
BUILD="$BASE/Compilacion_ARM64/Engine_Vulkan"
OLDVER="$BASE/Portable_CVSNK_v1.0"
DEST="$BASE/Portable_CVSNK_v1.1"
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || { echo "Usa Terminal en un Mac Apple Silicon fuera de Rosetta."; exit 1; }
[[ -d "$ENGINE" && -f "$BUILD/build.ninja" ]] || { echo "Falta el proyecto de CVSNK o Engine_Vulkan en M2Lenovo."; exit 1; }
if [[ -e "$DEST" || -L "$DEST" ]]; then
  DEST=$(mktemp -d "$BASE/.reserva.XXXXXX")
  n=${DEST##*.}
  rmdir "$DEST"
  DEST="$BASE/Portable_CVSNK_v1.1-$n"
fi
for tool in ninja python3 xcrun otool install_name_tool lipo codesign; do
 command -v "$tool" >/dev/null || { echo "Falta $tool"; exit 1; }
done
xcrun --find swiftc >/dev/null
WORK=$(mktemp -d "$BASE/.crear-CVSNK11.XXXXXX")
trap 'if [[ "$WORK" == "$BASE"/.crear-CVSNK11.?????? ]]; then rm -rf -- "$WORK"; fi' EXIT
STAGE="$WORK/Portable"
APP="$STAGE/Capcom vs SNK Pro.app"
R="$APP/Contents/Resources"
F="$APP/Contents/Frameworks"
D="$STAGE/CVSNK_Data"
export TMPDIR="$WORK/tmp" CLANG_MODULE_CACHE_PATH="$WORK/clang-cache"
mkdir -p "$R" "$F" "$APP/Contents/MacOS" "$D" "$TMPDIR"
echo '1/5 · K.O. por píxel y filtro de vídeo'
python3 - "$BASE" "$WORK" <<'PYCOMPILE'
import os,sys,subprocess as sp,shutil,shlex,struct,re,tempfile,traceback,zlib,zipfile
from pathlib import Path
HEADER=r"""// Screen-space translucent ordering for single-sample Vulkan triangle strips.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
namespace ko64 {
using V=std::array<float,14>;
struct Run { int y,l,r,pass; };
struct Tri {
    V a,b,c;
    unsigned src,seq;
    float low,high;
    double det,dx,dy;
    std::vector<Run> runs;
    bool setup(){
        double bx=double(b[0])-a[0], by=double(b[1])-a[1],cx=double(c[0])-a[0],cy=double(c[1])-a[1];
        det=bx*cy-by*cx;
        if(std::abs(det)<1e-12 || !std::isfinite(det)) return false;
        dx=((double(b[2])-a[2])*cy-(double(c[2])-a[2])*by)/det;
        dy=((double(c[2])-a[2])*bx-(double(b[2])-a[2])*cx)/det;
        low=std::min({a[2],b[2],c[2]});high=std::max({a[2],b[2],c[2]});
        return true;
    }
    double depth(double x,double y) const {return a[2]+dx*(x-a[0])+dy*(y-a[1]);}
    V vertex(double x,double y) const{
        const double u=((x-a[0])*(double(c[1])-a[1])-(y-a[1])*(double(c[0])-a[0]))/det;
        const double v=((y-a[1])*(double(b[0])-a[0])-(x-a[0])*(double(b[1])-a[1]))/det;
        const double w=1-u-v;
        const double z=depth(x,y);
        V r{}; r[0]=float(x);r[1]=float(y);r[2]=float(z);
        if(std::abs(r[2])<1.e-20f) r[2]=1.e-20f;
        for(unsigned k=3;k<13;++k)
            r[k]=float((w*a[2]*a[k]+u*b[2]*b[k]+v*c[2]*c[k])/r[2]);
        r[13]=float(w*a[13]+u*b[13]+v*c[13]);
        return r;
    }
    void add(int x,int y,int pass){
        if(!runs.empty() && runs.back().y==y && runs.back().r==x && runs.back().pass==pass)
            ++runs.back().r;
        else runs.push_back({y,x,x+1,pass});
    }
};
struct Stats { unsigned long long samples=0,changes=0,spans=0; int maxpass=0; unsigned parts=0; };
struct Grid { int width,height;double left,top,sx,sy; };
struct Sample {double z; int id;};
struct Draw {int pass,id;std::size_t start,end;};
inline int bound(double x,int n){return int(std::clamp(std::ceil(x-.5),0.,double(n)));}
inline void raster(std::vector<Tri>& t,int begin,int end,const Grid& g,Stats& stats){
    std::vector<std::vector<int>> rows(static_cast<std::size_t>(g.height));
    for(int i=begin;i<end;++i){
        const auto& s=t[i];
        int y0=bound((std::min({s.a[1],s.b[1],s.c[1]})-g.top)*g.sy,g.height);
        int y1=bound((std::max({s.a[1],s.b[1],s.c[1]})-g.top)*g.sy,g.height);
        for(int y=y0;y<y1;++y) rows[y].push_back(i);
    }
    std::vector<std::vector<Sample>> pixels(static_cast<std::size_t>(g.width));
    for(int y=0;y<g.height;++y){
        if(rows[y].empty())continue;
        const double py=g.top+(y+.5)/g.sy;
        int first=g.width,last=0;
        for(int i:rows[y]){
            const auto& s=t[i];
            const V* vs[]={&s.a,&s.b,&s.c,&s.a};
            double x0=1e60,x1=-1e60;
            for(unsigned k=0;k<3;++k){
                const V& a=*vs[k];const V& b=*vs[k+1];
                if((a[1]<=py)==(b[1]<=py)) continue;
                const double x=a[0]+(py-a[1])*(double(b[0])-a[0])/(double(b[1])-a[1]);
                x0=std::min(x0,x);x1=std::max(x1,x);
            }
            if(x0>=x1)continue;
            int l=bound((x0-g.left)*g.sx,g.width),r=bound((x1-g.left)*g.sx,g.width);
            if(l>=r)continue;
            first=std::min(first,l);last=std::max(last,r);
            for(int x=l;x<r;++x){
                const double z=s.depth(g.left+(x+.5)/g.sx,py);
                pixels[x].push_back({z,i});
            }
        }
        for(int x=first;x<last;++x){
            auto& p=pixels[x];
            if(p.empty())continue;
            stats.samples+=p.size();
            auto less=[&](const Sample& a,const Sample& b){
                return a.z==b.z?t[a.id].seq<t[b.id].seq:a.z<b.z;
            };
            if(!std::is_sorted(p.begin(),p.end(),less)){
                std::sort(p.begin(),p.end(),less);++stats.changes;
            }
            // Draw order is (pass, triangle index). Increment pass exactly at inversions.
            int pass=0,prev=-1;
            for(const auto& v:p){
                if(v.id<prev)++pass;
                t[v.id].add(x,y,pass);prev=v.id;
            }
            stats.maxpass=std::max(stats.maxpass,pass);
            p.clear();
        }
    }
}
template<class List,class Buffer>
void emit(std::vector<Tri>& ts,int begin,int end,const Grid& g,Stats& stats,
          const List& list,Buffer& buf,List& output){
    std::vector<Draw> draws;
    for(int i=begin;i<end;++i){
        auto& runs=ts[i].runs;
        if(runs.empty()||std::all_of(runs.begin(),runs.end(),[&](const Run& r){return r.pass==runs[0].pass;})){
            draws.push_back({runs.empty()?0:runs[0].pass,i,0,0});continue;
        }
        std::sort(runs.begin(),runs.end(),[](const Run& a,const Run& b){
            if(a.pass!=b.pass)return a.pass<b.pass;
            return a.y==b.y?a.l<b.l:a.y<b.y;
        });
        for(std::size_t j=0;j<runs.size();){
            auto k=j+1;while(k<runs.size()&&runs[j].pass==runs[k].pass)++k;
            draws.push_back({runs[j].pass,i,j,k});j=k;
        }
    }
    std::sort(draws.begin(),draws.end(),[](const Draw& a,const Draw& b){
        return a.pass==b.pass?a.id<b.id:a.pass<b.pass;
    });
    auto append=[&](const V& v){buf.insert(buf.end(),v.begin(),v.end());};
    for(const auto& d:draws){
        const auto& s=ts[d.id];auto p=list[s.src];
        p.first=static_cast<std::uint32_t>(buf.size()/14);
        if(d.start==d.end){
            append(s.a);append(s.b);append(s.c);
        }else{
            ++stats.parts;
            V prev{};
            for(auto k=d.start;k<d.end;++k){
                const Run& r=s.runs[k];++stats.spans;
                double l=g.left+r.l/g.sx,h=g.left+r.r/g.sx;
                double y=g.top+r.y/g.sy,y1=g.top+(r.y+1)/g.sy;
                // Maintain front/back winding. Two degenerate connector vertices join adjacent quads.
                if(s.det<0)std::swap(l,h);
                V first=s.vertex(l,y);
                if(k>d.start){append(prev);append(first);}
                append(first);append(s.vertex(h,y));append(s.vertex(l,y1));prev=s.vertex(h,y1);append(prev);
            }
        }
        p.count=static_cast<std::uint32_t>(buf.size()/14-p.first);
        output.push_back(p);
    }
}
template<class List,class Buffer>
bool prepare(const List& list,Buffer& buf,List& output,bool autosort,const Grid& g){
    static unsigned frame=0;++frame;
    const char* mode=std::getenv("CVSNK_KO_MODE");if(!mode)mode="pixel";
    if(list.empty()||!std::strcmp(mode,"base"))return false;
    if(!std::strcmp(mode,"orden")||!autosort){output.assign(list.begin(),list.end());return true;}
    std::vector<Tri> ts;ts.reserve(list.size()*2);
    unsigned slopes=0;
    for(unsigned i=0;i<list.size();++i){
        const auto& p=list[i];
        if(std::size_t(p.first)+p.count>buf.size()/14)return false;
        auto get=[&](unsigned k){
            V v{};std::copy_n(buf.data()+14*(std::size_t(p.first)+k),14,v.data());return v;
        };
        for(unsigned k=2;k<p.count;++k){
            Tri t{};t.a=get(k-2);t.b=get(k-1);t.c=get(k);
            if(k&1u)std::swap(t.a,t.b);
            t.src=i;t.seq=static_cast<unsigned>(ts.size());
            if(!t.setup())continue;
            if(!std::isfinite(t.dx)||!std::isfinite(t.dy)||!std::isfinite(t.low))return false;
            if(t.low<t.high)++slopes;
            ts.push_back(std::move(t));
        }
    }
    std::stable_sort(ts.begin(),ts.end(),[](const Tri& a,const Tri& b){return a.low<b.low;});
    const int n=static_cast<int>(ts.size());
    Stats stats;
    const bool pixel=!std::strcmp(mode,"pixel");
    if(std::getenv("CVSNK_KO_VERBOSE") && frame==1){
        std::array<unsigned,64> blend{};
        std::array<unsigned,4> cull{};
        float zmin=1e30f,zmax=-1e30f;
        unsigned flat=0,zero=0,neg=0,disabled=0;
        for(const auto& t:ts){
            zmin=std::min(zmin,t.low);zmax=std::max(zmax,t.high);
            flat+=(t.low==t.high);zero+=(t.low==0);neg+=(t.low<0);
            const auto& p=list[t.src];++blend[(p.tsp>>26)&63u];++cull[(p.isp>>27)&3u];
            disabled+=(p.isp>>26)&1u;
        }
        std::fprintf(stderr,"[Z] range=%.9g..%.9g flat=%u zero=%u neg=%u ZWriteDisable=%u cull=%u/%u/%u/%u\n",
            double(zmin),double(zmax),flat,zero,neg,disabled,cull[0],cull[1],cull[2],cull[3]);
        for(unsigned k=0;k<64;++k)if(blend[k])
            std::fprintf(stderr,"[Blend] src=%u dst=%u triangles=%u\n",k>>3,k&7u,blend[k]);
    }
    output.reserve(ts.size());
    buf.reserve(buf.size()+ts.size()*42);
    for(int i=0;i<n;){
        // Disjoint intervals cannot change relative order. Only rasterize overlapping ranges.
        float top=ts[i].high;
        int j=i+1;
        while(j<n && ts[j].low<=top){top=std::max(top,ts[j].high);++j;}
        if(pixel && j>i+1 && top>ts[i].low)raster(ts,i,j,g,stats);
        emit(ts,i,j,g,stats,list,buf,output);
        i=j;
    }
    if(frame<3||frame%180==0||(frame>=2900 && frame<=3900 && frame%5==0)||std::getenv("CVSNK_KO_VERBOSE"))
        std::fprintf(stderr,"[KO64] %s frame=%u strips=%zu tri=%d slopes=%u samples=%llu reordered=%llu passes=%d pieces=%u spans=%llu\n",
          mode,frame,list.size(),n,slopes,stats.samples,stats.changes,stats.maxpass+1,stats.parts,stats.spans);
    return true;
}
}
"""
ROOT=Path('/Volumes/M2Lenovo/DC_PORTS/CVSNK')
ENGINE=ROOT/'Herramientas/dreamcomp/engine'
BUILD=ROOT/'Compilacion_ARM64/Engine_Vulkan'
CFG=ENGINE/'games/capcomvssnkpro/capcomvssnkpro.toml'
GAME='capcomvssnkpro_boot'
VIEW='dream_render_view'

def patch(src):
    start=src.index('void Renderer::draw(')
    pos=src.index('const VkDeviceSize bytes = staging_',start)
    a=src.index('struct Item {',pos)
    b=src.index('// User tile clip',a)
    if 'kFloatsPerVertex' not in src[start:pos] or 'ListType::Translucent' not in src[a:b]:
        raise ValueError('Formato de vértices o lista diferente. Se detuvo el parche.')
    block="""
    static_assert(kFloatsPerVertex == 14,"KO64 incompatible vertex format");
    std::vector<Polygon> koPolys;
    const bool koSorted=ko64::prepare(frame.lists[static_cast<unsigned>(ListType::Translucent)],
                                    staging_,koPolys,geometry.autosort,
                                    {int(target.width),int(target.height),geometry.left,geometry.top,
                                     double(target.width)/geometry.width,double(target.height)/geometry.height});
    """
    items="""
    struct Item { const Polygon* poly; float depth; bool blended; bool alpha_test; };
    std::vector<Item> items;
    auto add_list=[&](ListType list,bool blended,bool alpha_test){
        for(const Polygon& p:frame.lists[static_cast<unsigned>(list)]){
            float z=1e30f;
            for(std::uint32_t j=0;j<p.count;++j)
                z=std::min(z,frame.vertices[p.first+j].z);
            items.push_back({&p,z,blended,alpha_test});
        }
    };
    add_list(ListType::Opaque,false,false);
    add_list(ListType::PunchThrough,false,true);
    const std::size_t translucent_start=items.size();
    if(koSorted){
        for(const Polygon& p:koPolys) items.push_back({&p,0.f,true,false});
    }else{
        add_list(ListType::Translucent,true,false);
        std::stable_sort(items.begin()+static_cast<std::ptrdiff_t>(translucent_start),items.end(),
                         [](const Item& a,const Item& b){return a.depth<b.depth;});
    }
    """
    tail=src[b:]
    if 'vkCmdDraw(cmd, p.count, 1, p.first, 0);' not in tail or 'const Polygon& p = *item.poly;' not in tail:
        raise ValueError('La etapa de dibujo local es distinta de la referencia.')
    return '#include "ko.hpp"\n'+src[:pos]+block+src[pos:a]+items+tail

def commands(target):
    data=sp.check_output(['ninja','-t','commands',target],cwd=BUILD,stderr=sp.STDOUT,text=True)
    return data.splitlines()

def compiler(line):
    # Use only the C++ compiler stage of a CMake/Ninja rule, never a shell.
    tokens=shlex.split(line)
    for i,tok in enumerate(tokens):
        if Path(tok).name in ('clang++','c++','g++','clang','clang++-18','clang++-19','clang++-20'):
            cmd=[]
            for t in tokens[i:]:
                if t in ('&&',';','||','|'):break
                if t.startswith('@') or t.startswith(('-Wl,-map,','-save-temps','-ftime-trace','-fprofile-generate')):
                    raise ValueError('La regla contiene argumentos que requieren revisión.')
                cmd.append(t)
            if '-o' in cmd:return cmd
    raise ValueError('No se identificó la regla de clang++')

def select(lines,target):
    for line in reversed(lines):
        if target not in line or ' -o ' not in line:continue
        try:cmd=compiler(line)
        except ValueError:continue
        if Path(cmd[cmd.index('-o')+1]).name==target and '-c' not in cmd:return cmd
    raise ValueError('No se encontró el enlace de '+target)

def compile_rule(lines):
    for line in lines:
        if 'vk/renderer.cpp' in line and ' -c ' in line and ' -o ' in line:
            cmd=compiler(line)
            if any(t.endswith('/vk/renderer.cpp') for t in cmd):return cmd
    raise ValueError('Falta la regla de compilación del renderizador.')

def compile_one(rule,src,out,boot=False):
    cmd=[rule[0]]
    i=1
    while i<len(rule):
        t=rule[i];i+=1
        if t in ['-MT','-MQ','-MF','-o','-MJ','--serialize-diagnostics']:i+=1;continue
        if t in ['-c','-MD','-MMD','-MP','-MG'] or t.endswith(('/vk/renderer.cpp','/runtime/boot/boot_main.cpp')):continue
        cmd.append(t)
    cmd+=['-I'+str(ENGINE/'render/src/vk'),'-I'+str(ENGINE/'render/src'),
          '-Wno-error','-c',str(src),'-o',str(out)]
    if boot:cmd.insert(1,'-I'+str(ENGINE/'runtime/boot'))
    execute(cmd)

def execute(cmd):
    with (W/'compilacion.log').open('ab') as f:
        f.write(('\n'+shlex.join(cmd)+'\n').encode());f.flush()
        sp.run(cmd,cwd=BUILD,stdout=f,stderr=sp.STDOUT,check=True)

def present(source,shader):
    # Keep the presenter ABI and all existing antialiasing intact. The unused mode.y
    # supplies an intensity selected once on launch. Do not touch alpha overlays.
    def once(text,old,new):
        if text.count(old)!=1:raise ValueError('Código de presentación incompatible: '+old)
        return text.replace(old,new)
    if 'float mode[2]' not in source or 'vec2 mode;' not in shader:
        raise ValueError('Faltan los parámetros de vídeo de DreamComp')
    shader=once(shader,'void main() {','void sampleVideo() {')+r"""
void main() {
    sampleVideo();
    if (push.mode.x < 0.5 && push.mode.y > 0.0 && (int(gl_FragCoord.y) & 1) == 1) {
        colour.rgb *= (1.0 - push.mode.y);
    }
}
"""
    source=once(source,'#include "present_frag.h"','#include <cstdlib>\n#include <cstdio>\n#include "portable_frag.h"')
    source=once(source,'    switch (opts.fit) {',r'''    static const float scanAmount = []() {
        const char* value = std::getenv("CVSNK_LINES");
        const int pct = !value ? 0 : std::strcmp(value,"8")==0 ? 8 :
                        std::strcmp(value,"12")==0 ? 12 : std::strcmp(value,"18")==0 ? 18 : 0;
        std::fprintf(stderr,"[CVSNK11] scanlines=%d\n",pct);
        return float(pct) / 100.0f;
    }();
    push.mode[1] = overlay_layer ? 0.0f : scanAmount;
    switch (opts.fit) {''')
    return source,shader

def header(data):
    if len(data)<20 or len(data)%4 or data[:4]!=b'\x03\x02#\x07':
        raise ValueError('Shader SPIR-V no válido')
    return 'static constexpr std::uint32_t present_frag[] = {\n'+','.join(hex(x[0])+'u' for x in struct.iter_unpack('<I',data))+'\n};\n'

def build_port():
    lines=commands(GAME)
    rule=compile_rule(lines)
    code=(ENGINE/'render/src/vk/renderer.cpp').read_text()
    try: modified=patch(code)
    except ValueError:
        path='engine/render/src/vk/renderer.cpp'
        git=['git','-C',str(ENGINE.parent)]
        if sp.check_output(git+['rev-parse','2f7b7c3:'+path],text=True).strip()!='4c030342e268cee2ad03731dcf3e9961a167c693':
            raise RuntimeError('Versión del renderizador incompatible.')
        modified=patch(sp.check_output(git+['show','2f7b7c3:'+path],text=True))
    src,glsl=present((ENGINE/'render/src/vk/present.cpp').read_text(),(ENGINE/'render/shaders/present.frag').read_text())
    (W/'ko.hpp').write_text(HEADER)
    (W/'renderer.cpp').write_text(modified)
    (W/'present.cpp').write_text(src)
    (W/'portable.frag').write_text(glsl)
    glslc=shutil.which('glslc')
    if not glslc:
        match=re.search(r'^DREAM_GLSLC:FILEPATH=(.+)$',(BUILD/'CMakeCache.txt').read_text(),re.M)
        if match and Path(match[1]).is_file():glslc=match[1]
    if not glslc:raise RuntimeError('Falta glslc de shaderc en Homebrew.')
    execute([glslc,'--target-env=vulkan1.1','-O','-o',str(W/'filter.spv'),str(W/'portable.frag')])
    (W/'portable_frag.h').write_text(header((W/'filter.spv').read_bytes()))
    for name in ['renderer','present']:
        print('Compilando',name+'.cpp')
        compile_one(rule,W/(name+'.cpp'),W/(name+'.o'))
    link=select(lines,GAME)
    link[link.index('-o')+1]=str(W/'cvsnk_game')
    idx=next(i for i,t in enumerate(link) if t.endswith('libdream_render_vk.a'))
    link[idx:idx]=[str(W/'renderer.o'),str(W/'present.o')]
    execute(link)
    if not (W/'cvsnk_game').is_file():raise RuntimeError('Falló el enlace ARM64')

if __name__=='__main__':
    ROOT=Path(sys.argv[1]);W=Path(sys.argv[2])
    ENGINE=ROOT/'Herramientas/dreamcomp/engine'
    BUILD=ROOT/'Compilacion_ARM64/Engine_Vulkan'
    try:build_port()
    except Exception:
        if (W/'compilacion.log').exists():print((W/'compilacion.log').read_text(errors='replace')[-1900:])
        raise
PYCOMPILE
cp "$WORK/cvsnk_game" "$APP/Contents/MacOS/cvsnk_game"
chmod 755 "$APP/Contents/MacOS/cvsnk_game"
echo '2/5 · Lanzador y ajustes de vídeo'
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>CVSNK</string><key>CFBundleIdentifier</key><string>local.cvsnk.portable11</string><key>CFBundleName</key><string>Capcom vs SNK Pro</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>11</string><key>CFBundleShortVersionString</key><string>1.1</string><key>CFBundleIconFile</key><string>Game.icns</string><key>NSHighResolutionCapable</key><true/></dict></plist>
PLIST
cat > "$WORK/Launcher.swift" <<'SWIFT'
import SwiftUI
import AppKit
import GameController

final class Game: ObservableObject {
    @Published var fullscreen = false
    @Published var fps = false
    @Published var scale = 1
    @Published var running = false
    @Published var status = "Listo para jugar"
    @Published var controller = false
    private var process: Process?
    private var timer: Timer?
    let base = Bundle.main.bundleURL.deletingLastPathComponent().path
    init() {
        controller = !GCController.controllers().isEmpty
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.controller = !GCController.controllers().isEmpty }
    }
    func play(lines: Int) {
        guard !running else { return }
        guard FileManager.default.fileExists(atPath: base + "/CVSNK_Data/capcomvssnkpro.toml") else {
            status = "Falta CVSNK_Data junto a la aplicación"
            return
        }
        let engine = base + "/CVSNK_Data"
        let exe = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/cvsnk_game").path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.currentDirectoryURL = URL(fileURLWithPath: engine)
        var args = ["--config", engine + "/capcomvssnkpro.toml", "--window", "--rtc-seed", "1", "--vmu", engine + "/vmu.bin", "--scale", String(scale)]
        if fullscreen { args.append("--fullscreen") }; if fps { args.append("--fps") }
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        for k in ["DREAM_INTERP_FUNCS", "DREAM_TRACE_RETURNS", "DREAM_TRACE_NONLOCAL", "DREAM_CVSNK_FORCE_TRI_SORT"] { env.removeValue(forKey:k) }
        env["DREAM_INTERP_RANGE"] = "0x0c161eb0:0x0c162200"
        env["CVSNK_KO_MODE"] = "pixel"
        env["CVSNK_LINES"] = String(lines)
        env.removeValue(forKey: "CVSNK_KO_VERBOSE")
        env["DREAM_STOP_ON_UNMAPPED"] = "1"
        env["VK_DRIVER_FILES"] = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/MoltenVK_icd.json").path
        env["PATH"] = "/usr/bin:/bin"
        env.removeValue(forKey: "VK_ICD_FILENAMES")
        env.removeValue(forKey: "DYLD_LIBRARY_PATH")
        env["SDL_VULKAN_LIBRARY"] = Bundle.main.bundleURL.appendingPathComponent("Contents/Frameworks/libvulkan.1.dylib").path
        p.environment = env
        let log = URL(fileURLWithPath: base + "/CVSNK_Data/Ultima_Ejecucion.txt")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: log) else { status = "No se pudo abrir el registro"; return }
        p.standardOutput = handle; p.standardError = handle
        p.terminationHandler = { [weak self] proc in
            try? handle.close()
            DispatchQueue.main.async { self?.running = false; self?.status = proc.terminationStatus == 0 ? "Partida finalizada" : "Salida \(proc.terminationStatus) · revisar registro"; self?.process = nil }
        }
        do { try p.run(); process = p; running = true; status = "Juego en ejecución" }
        catch { try? handle.close(); status = error.localizedDescription }
    }
}
struct Launcher: View {
    @StateObject var game = Game()
    @AppStorage("CVSNKScanlines") private var scanlines = false
    @AppStorage("CVSNKAmount") private var strength = 12
    @State var panel = ""
    let orange = Color(red:1,green:0.45,blue:0.13)
    var body: some View {
        ZStack {
            Color(red:0.055,green:0.065,blue:0.09)
            if let url = Bundle.main.url(forResource:"Artwork",withExtension:"jpg") ?? Bundle.main.url(forResource:"Cover",withExtension:"jpg"), let art = NSImage(contentsOf:url) {
                GeometryReader { g in Image(nsImage:art).resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped() }
            }
            LinearGradient(colors:[.black.opacity(0.98),.black.opacity(0.72),.black.opacity(0.15)],startPoint:.leading,endPoint:.trailing)
            VStack(alignment:.leading,spacing:16) {
                HStack { Text("DREAMCAST  /  APPLE SILICON").font(.system(size:12,weight:.bold,design:.monospaced)).foregroundStyle(orange); Spacer(); Text(game.controller ? "● MANDO CONECTADO" : "○ SIN MANDO DETECTADO").font(.system(size:11,weight:.bold)).foregroundStyle(game.controller ? .green : .gray) }
                Spacer()
                Text("CAPCOM vs. SNK").font(.system(size:47,weight:.black,design:.default)).foregroundStyle(.white).shadow(radius:8)
                Text("MILLENNIUM FIGHT 2000 PRO").font(.system(size:19,weight:.heavy,design:.monospaced)).foregroundStyle(orange)
                Text("EDICIÓN DREAMCAST  •  DREAMCOMP  •  ARM64").font(.system(size:11,weight:.semibold)).foregroundStyle(.white.opacity(0.7))
                VStack(spacing:9) {
                    Button { game.play(lines: scanlines ? strength : 0) } label: { HStack { Image(systemName:"play.fill"); Text(game.running ? "EN EJECUCIÓN" : "JUGAR AHORA"); Spacer() }.padding(13).frame(maxWidth:.infinity).background(orange).foregroundStyle(.black).cornerRadius(7) }.buttonStyle(.plain).disabled(game.running)
                    ForEach(["CONTROLES","AJUSTES","ARCHIVOS Y PARTIDAS","SALIR"],id:\.self) { item in
                        Button { if item == "SALIR" { NSApp.terminate(nil) } else { panel = item } } label: { HStack { Image(systemName:["CONTROLES":"gamecontroller","AJUSTES":"gearshape","ARCHIVOS Y PARTIDAS":"folder","SALIR":"power"][item] ?? "circle"); Text(item); Spacer(); Image(systemName:"chevron.right") }.padding(11).background(.black.opacity(0.70)).overlay(RoundedRectangle(cornerRadius:6).stroke(.white.opacity(0.20))).cornerRadius(6) }.buttonStyle(.plain)
                    }
                }.font(.system(size:14,weight:.bold)).frame(width:310)
                Text(game.status).font(.caption).foregroundStyle(.white.opacity(0.75))
                Spacer()
                Divider().overlay(.white.opacity(0.2))
                HStack { Text("ARCADE  /  4 BOTONES DE ATAQUE  /  VULKAN"); Spacer(); Text("PORT v0.6.4  •  PORTABLE 1.1") }.font(.system(size:10,weight:.bold,design:.monospaced)).foregroundStyle(.white.opacity(0.65))
            }.padding(32)
        }.foregroundStyle(.white).frame(width:940,height:590).preferredColorScheme(.dark)
        .sheet(isPresented:Binding(get:{ !panel.isEmpty },set:{ if !$0 { panel = "" } })) {
            VStack(alignment:.leading,spacing:18) {
                Text(panel).font(.title.bold())
                if panel == "AJUSTES" {
                    Toggle("Pantalla completa",isOn:$game.fullscreen)
                    Toggle("Mostrar FPS",isOn:$game.fps)
                    Picker("Escala de renderizado",selection:$game.scale) { ForEach(1...4,id:\.self) { Text("\($0)×").tag($0) } }
                    Divider()
                    Toggle("Scanlines finas",isOn:$scanlines)
                        .toggleStyle(.switch).tint(orange)
                    Picker("Intensidad",selection:$strength) {
                        Text("8 %").tag(8)
                        Text("12 %").tag(12)
                        Text("18 %").tag(18)
                    }.pickerStyle(.segmented).disabled(!scanlines)
                    Text("Una línea de un píxel cada dos filas.").font(.caption).foregroundStyle(.secondary)
                    Text("Los ajustes se aplican al iniciar la siguiente partida.").font(.caption)
                } else if panel == "CONTROLES" {
                    Text("El mando Xbox usa la configuración de DreamComp.")
                    Text("Flechas = dirección · Z/X/A/S = botones A/B/X/Y · Q/W = gatillos · Return = Start.")
                    Text("Alt + Enter para pantalla completa · F10 para FPS · F11 para captura completa · F12 para captura de imagen · Esc para salir.")
                    Text("El lanzador conserva tu asignación de botones.").font(.caption)
                } else {
                    Text("Los archivos y partidas se guardan en CVSNK_Data.")
                    Button("Abrir carpeta de datos") { NSWorkspace.shared.open(URL(fileURLWithPath:game.base + "/CVSNK_Data")) }
                    Button("Abrir registro de ejecución") { NSWorkspace.shared.open(URL(fileURLWithPath:game.base + "/CVSNK_Data/Ultima_Ejecucion.txt")) }
                }
                Button("Cerrar") { panel = "" }.keyboardShortcut(.defaultAction)
            }.padding(28).frame(width:480).fixedSize(horizontal:false,vertical:true)
        }
    }
}
@main struct CVSNKApp: App { var body: some Scene { WindowGroup { Launcher() }.windowResizability(.contentSize) } }
SWIFT

for f in Artwork.jpg Cover.jpg Game.icns; do
 for bundle in "$OLDVER/Capcom vs SNK Pro.app" "$BASE/Lanzador/Capcom vs SNK Pro.app"; do
  if [[ -s "$bundle/Contents/Resources/$f" ]]; then cp -p "$bundle/Contents/Resources/$f" "$R/$f"; break; fi
 done
done
xcrun swiftc -swift-version 5 -O -parse-as-library -module-cache-path "$WORK/swift-cache" -target arm64-apple-macosx13.0 "$WORK/Launcher.swift" -o "$APP/Contents/MacOS/CVSNK" -framework SwiftUI -framework AppKit -framework GameController
plutil -lint "$APP/Contents/Info.plist"
echo '3/5 · Bibliotecas de Vulkan y SDL'
python3 - "$APP" <<'PYLIB'
import pathlib,subprocess,sys,shutil,re,os
app=pathlib.Path(sys.argv[1]); fw=app/'Contents/Frameworks'; exe=app/'Contents/MacOS/cvsnk_game'
def run(*a): return subprocess.check_output(a,text=True)
def rpaths(p):
 s=run('otool','-l',str(p)); return re.findall(r'cmd LC_RPATH\s+cmdsize \d+\s+path (.*?) \(offset',s)
def expand(x,p): return x.replace('@loader_path',str(p.parent)).replace('@executable_path',str(exe.parent))
roots=[pathlib.Path('/opt/homebrew/lib'),pathlib.Path('/opt/homebrew/opt/molten-vk/lib'),pathlib.Path('/opt/homebrew/opt/vulkan-loader/lib'),pathlib.Path('/opt/homebrew/opt/sdl3/lib')]
queue=[(exe,exe)]; seen={}; processed=set()
def add(src):
 src=src.resolve(); name=src.name; dst=fw/name
 if name in seen:
  if seen[name]!=src: raise RuntimeError('Bibliotecas incompatibles: '+name)
 else:
  seen[name]=src; shutil.copy2(src,dst); dst.chmod(0o755); queue.append((src,dst))
 return dst
for name in ['libMoltenVK.dylib','libvulkan.1.dylib']:
 candidates=[r/name for r in roots if (r/name).exists()]
 if not candidates: raise RuntimeError('Falta '+name)
 add(candidates[0])
while queue:
 src,dst=queue.pop(0)
 if dst in processed: continue
 processed.add(dst)
 if dst!=exe: subprocess.check_call(['install_name_tool','-id','@rpath/'+dst.name,str(dst)])
 ids=run('otool','-D',str(src)).splitlines()[1:] if dst!=exe else []
 for line in run('otool','-L',str(src)).splitlines()[1:]:
  dep=line.strip().split(' (compatibility version')[0]
  if dep in ids or dep.startswith(('/usr/lib/','/System/Library/')): continue
  if dep.startswith('@rpath/'):
   rel=dep[len('@rpath/'):]; candidates=[pathlib.Path(expand(r,src))/rel for r in rpaths(src)]+[r/rel for r in roots]
  else: candidates=[pathlib.Path(expand(dep,src))]
  found=next((p for p in candidates if p.is_file()),None)
  if not found: raise RuntimeError('Dependencia no resuelta: '+dep+' de '+str(src))
  target=add(found)
  prefix='@executable_path/../Frameworks/' if dst==exe else '@loader_path/'
  subprocess.check_call(['install_name_tool','-change',dep,prefix+target.name,str(dst)])
 # Remove external rpaths to ensure no fallback to Homebrew.
 for rp in set(rpaths(dst)):
  if rp.startswith(('/opt/homebrew','/Volumes/','/Users/','/usr/local/')): subprocess.check_call(['install_name_tool','-delete_rpath',rp,str(dst)])
for p in processed:
 if 'arm64' not in run('lipo','-archs',str(p)).split(): raise RuntimeError('No ARM64: '+str(p))
 subprocess.check_call(['codesign','--force','--sign','-',str(p)])
import json
molten=next(p for p in fw.iterdir() if 'MoltenVK' in p.name)
# Preserve API version and portability metadata from installed ICD.
icd=json.loads(pathlib.Path('/opt/homebrew/opt/molten-vk/etc/vulkan/icd.d/MoltenVK_icd.json').read_text()); icd['ICD']['library_path']='../Frameworks/'+molten.name
(app/'Contents/Resources/MoltenVK_icd.json').write_text(json.dumps(icd))
# Loader may be dlopen'ed by SDL; expose a canonical name inside the bundle.
for name in ['libvulkan.1.dylib','libvulkan.dylib']:
 target=next((p for p in fw.iterdir() if p.name.startswith('libvulkan.') and not p.is_symlink()),None)
 if target and not (fw/name).exists(): (fw/name).symlink_to(target.name)
PYLIB

codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo '4/5 · Datos y copia independiente de la tarjeta de memoria'
python3 - "$BASE" "$D" <<'PYDATA'
from pathlib import Path as P
import sys,shutil,json,re,shlex,os
root,d=map(P,sys.argv[1:])
old=root/'Portable_CVSNK_v1.0/CVSNK_Data'
engine=root/'Herramientas/dreamcomp/engine'
project=engine/'games/capcomvssnkpro'
toml='capcomvssnkpro.toml'
def valid(src,disc):
    return (src/toml).is_file() and (src/'extracted/fs/1ST_READ.BIN').is_file() and disc.is_dir() and len(list(disc.glob('*.[gG][dD][iI]')))==1
for src,disc in [(old,old/'Disco'),(project,root/'Capcom vs. SNK Pro (Japan)')]:
    if valid(src,disc):break
else:raise SystemExit('Faltan el GDI japonés, los datos extraídos o la configuración del primer CVSNK Pro.')
for folder in (disc,src/'extracted'):
    if any(f.is_symlink() for f in folder.rglob('*')):raise SystemExit('Hay enlaces en '+str(folder)+'. Se detuvo la copia para evitar referencias externas.')
g=next(disc.glob('*.[gG][dD][iI]'))
lines=[x.strip() for x in g.read_text(encoding='utf-8-sig',errors='replace').splitlines() if x.strip()]
if not lines or not lines[0].isdigit() or int(lines[0])!=len(lines)-1:raise SystemExit('Índice GDI incompleto.')
for line in lines[1:]:
    row=shlex.split(line)
    if len(row)<6:raise SystemExit('Pista GDI inválida.')
    track=disc/' '.join(row[4:-1])
    if not track.is_file() or track.stat().st_size==0 or disc.resolve() not in track.resolve().parents:raise SystemExit('Revisa la pista '+track.name)
size=sum(f.stat().st_size for folder in [disc,src/'extracted'] for f in folder.rglob('*') if f.is_file())
if shutil.disk_usage(d).free<size+128*1024**2:raise SystemExit('Falta espacio para la copia en M2Lenovo.')
for srcdir,out in [(disc,d/'Disco'),(src/'extracted',d/'extracted')]:
    shutil.copytree(srcdir,out)
    for f in srcdir.rglob('*'):
        if f.is_file() and (out/f.relative_to(srcdir)).stat().st_size!=f.stat().st_size:raise SystemExit('Copia incompleta de '+f.name)
text=(src/toml).read_text()
text,n=re.subn(r'(?m)^(\s*image\s*=\s*).*$',lambda m:m[1]+json.dumps('Disco/'+g.name,ensure_ascii=False),text,count=1)
if n!=1:raise SystemExit('No se encontró la imagen en el TOML.')
(d/toml).write_text(text)
cards=[root/'Jugar_CVSNK_v064/vmu.bin',old/'vmu.bin',engine/'vmu.bin']
validcards=[v for v in cards if v.is_file() and v.stat().st_size==131072]
if validcards:
    v=max(validcards,key=lambda f:f.stat().st_mtime_ns)
    shutil.copyfile(v,d/'vmu.bin')
    if (d/'vmu.bin').read_bytes()!=v.read_bytes():raise SystemExit('Error al copiar la tarjeta.')
    print('Se copió la tarjeta más reciente de',v)
elif any(v.exists() for v in cards):raise SystemExit('Tamaño de VMU inesperado. Se conservaron todas las tarjetas originales.')
else:print('Se creará una tarjeta nueva al jugar.')
PYDATA
echo '5/5 · Verificación del paquete con el filtro apagado y encendido'
python3 - "$APP" "$D" "$WORK" <<'PYTEST'
import os,sys,subprocess as sp,shutil,plistlib,re
from pathlib import Path as P
app,d,w=map(P,sys.argv[1:])
exe=app/'Contents/MacOS/cvsnk_game'
fw=app/'Contents/Frameworks'
for binary in [exe,*[f for f in fw.iterdir() if f.is_file() and not f.is_symlink()]]:
    for line in sp.check_output(['otool','-L',str(binary)],text=True).splitlines()[1:]:
        dep=line.strip().split(' (compatibility version')[0]
        if dep.startswith(('/System/Library/','/usr/lib/')):continue
        if not dep.startswith(('@rpath/','@loader_path/','@executable_path/')) or not (fw/P(dep).name).is_file():
            sys.exit('Dependencia externa detectada en '+binary.name+' · '+dep)
env=os.environ.copy()
for key in ['DREAM_INTERP_FUNCS','DREAM_TRACE_RETURNS','DREAM_TRACE_NONLOCAL','DREAM_CVSNK_FORCE_TRI_SORT','CVSNK_KO_VERBOSE','VK_ICD_FILENAMES','DYLD_LIBRARY_PATH','DYLD_FALLBACK_LIBRARY_PATH']:
    env.pop(key,None)
env.update(CVSNK_KO_MODE='pixel',DREAM_INTERP_RANGE='0x0c161eb0:0x0c162200',DREAM_STOP_ON_UNMAPPED='1',VK_DRIVER_FILES=str(app/'Contents/Resources/MoltenVK_icd.json'),SDL_VULKAN_LIBRARY=str(fw/'libvulkan.1.dylib'),PATH='/usr/bin:/bin')
for pct in ['0','12']:
    env['CVSNK_LINES']=pct
    cwd=w/('test-'+pct);cwd.mkdir()
    logfile=w/('test-'+pct+'.log')
    with logfile.open('wb') as f:
        r=sp.run([str(exe),'--config',str(d/'capcomvssnkpro.toml'),'--window','--rtc-seed','1','--vmu',str(cwd/'prueba.bin'),'--scale','1','--max-frames','200'],env=env,cwd=cwd,stdout=f,stderr=sp.STDOUT,timeout=90)
    log=logfile.read_text(errors='replace')
    if r.returncode or '[CVSNK11] scanlines='+pct+'\n' not in log or 'frame limit' not in log:
        print(log[:1100],log[-550:])
        sys.exit('Falló la prueba del filtro al '+pct+' %. Mantén abiertas las ventanas de verificación.')
    print('Vídeo al '+pct+' % verificado.')
PYTEST
cat > "$STAGE/LEEME.txt" <<'README'
Capcom vs. SNK Pro · Portable 1.1 · Mac Apple Silicon

Conserva juntos Capcom vs SNK Pro.app y CVSNK_Data. Puedes mover la carpeta completa.
En Ajustes, activa Scanlines finas y elige 8 %, 12 % o 18 %. El filtro suaviza el brillo
de una fila de cada dos en la salida de vídeo. Se aplica al iniciar la siguiente partida.
La intensidad inicial es 12 % y el efecto viene apagado. La escala inicial es 1×.
El ajuste se recuerda en el Mac. F10 muestra los FPS y Esc cierra la partida.
Si a escalas altas baja el rendimiento, vuelve a 1×.
El motor usa la corrección del K.O. de la versión 0.6.4.
La tarjeta de esta carpeta es independiente. Guarda una copia de CVSNK_Data/vmu.bin.
La firma local es ad hoc. El paquete incluye las bibliotecas gráficas que necesita.
Uso personal con tu disco. Conserva los datos del juego en privado.
README
[[ ! -e "$DEST" && ! -L "$DEST" ]] || { echo "El destino ya existe, no se reemplazó."; exit 1; }
mv "$STAGE" "$DEST"
echo "Portable lista en $DEST"
open -R "$DEST/Capcom vs SNK Pro.app" || true
