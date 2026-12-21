// Original Calc84 artwork. Coordinates use a 1024-unit canvas.
// The generator emits opaque sRGB PNGs with no font, network or image dependencies.
const fs = require('node:fs');
const path = require('node:path');
const render = (size)=>{
 // Calc84, Cutout. Two hollow, rounded counters meet at the waist.
 const mix=(a,b,t)=>a.map((v,i)=>v+(b[i]-v)*t);
 const clamp=t=>Math.max(0,Math.min(1,t));
 function rc(x,y,cx,cy,hw,hh,r){
    const u=Math.abs(x-cx)-hw+r,v=Math.abs(y-cy)-hh+r;
    return Math.hypot(Math.max(0,u),Math.max(0,v))+Math.min(0,Math.max(u,v))-r;
 }
 function line(x,y,ax,ay,bx,by,r){
   const dx=bx-ax,dy=by-ay;
   const f=clamp(((x-ax)*dx+(y-ay)*dy)/(dx*dx+dy*dy));
   return Math.hypot(x-ax-dx*f,y-ay-dy*f)-r;
 }
 const row=size*3+1,buf=new Uint8Array(row*size);
 for (let j=0;j<size;j++) for(let i=0;i<size;i++){
   const x=(i+.5)*1024/size,y=(j+.5)*1024/size;
   const top=rc(x,y,304,388,166,170,146);
   const bottom=rc(x,y,304,628,184,182,154);
   const eight=Math.max(Math.min(top,bottom),-rc(x,y,304,385,66,67,62),-rc(x,y,304,628,80,78,72));
   const four=Math.min(line(x-18,y,708,275,549,585,54),line(x-18,y,550,585,849,585,54),line(x-18,y,787,437,787,757,54));
   const mark=Math.min(eight,four);
   const shine=clamp(1-Math.hypot(x-128,y+100)/1230);
   const bg=mix([7,15,34],[24,57,80],shine);
   const light=mix([135,242,225],[26,193,173],clamp(Math.round((y-220)/590*45)/45));
   const fill=four<eight?light:mix([246,251,255],[204,229,246],clamp(Math.round((y-221)/590*26)/26));
   const color=mix(bg,fill,clamp(.5-mark*size/1024));
   const pos=j*row+1+3*i;
   for(let k=0;k<3;k++)buf[pos+k]=Math.round(color[k]);
 }
 return buf
};
const png = (n,data,compress=false)=>{
 const big=n=>[n>>>24,(n>>>16)&255,(n>>>8)&255,n&255];
 const crc=(d)=>{let c=-1;for(const b of d){c^=b;for(let i=0;i<8;i++)c=(c>>>1)^((c&1)?0xedb88320:0)}return (~c)>>>0};
 const chunk=(t,d)=>{let body=[...t].map(c=>c.charCodeAt(0)).concat([...d]);return big(d.length).concat(body,big(crc(body)))};
 let z=[120,1],acc=0,bits=0;
 function put(v,k){acc|=v<<bits;bits+=k;while(bits>=8){z.push(acc&255);acc>>>=8;bits-=8}}
 function reverse(v,k){let r=0;while(k--){r=r*2+(v&1);v>>>=1}return r}
 function lit(v){let k=v<144?8:v<256?9:v<280?7:8;let c=v<144?v+48:v<256?v+256:v<280?v-256:v-88;put(reverse(c,k),k)}
 put(3,3);
 const lens=[3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258]
 for(let i=0;i<data.length;){
   let m=0;if(i>=3)while(m<258&&i+m<data.length&&data[i+m]===data[i-3+m])m++;
   if(m<3){lit(data[i++]);continue}
   let l=0;while(l<28&&m>=lens[l+1])l++;lit(257+l);
   if(l>=8&&l<28)put(m-lens[l],(l>>2)-1)
   put(reverse(2,5),5);i+=m
 }
 lit(256);if(bits)z.push(acc&255);let a=1,b=0;for(let d of data){a=(a+d)%65521;b=(b+a)%65521}z=z.concat(big((b<<16)|a))
 if (compress) z = require('node:zlib').deflateSync(data, { level: 9 });
 return new Uint8Array([137,80,78,71,13,10,26,10].concat(chunk('IHDR',[...big(n),...big(n),8,2,0,0,0]),chunk('sRGB',[0]),chunk('IDAT',z),chunk('IEND',[])))
};
for (const [n,name] of [[1024, 'Icons/Classic.png'], [256,'Sources/Calc84/Resources/Icons/Classic.png']]) {
    const target = path.join(__dirname, '..', name);
    const data = png(n, render(n));
    if (process.argv.includes('--check')) {
        if (!fs.readFileSync(target).equals(data)) throw Error('Regenerate ' + name);
    } else fs.writeFileSync(target, data);
}

// The approved PNGs are tracked so CI verification and building have no renderer dependency.
// Only developers intentionally regenerating the exports need @resvg/resvg-js 2.6.2.
const root=path.join(__dirname, '..');
const check=process.argv.includes('--check');
const manifestPath=path.join(root,'Icons','checksums.json');
const known=check ? JSON.parse(fs.readFileSync(manifestPath,'utf8')) : {};
const hashes={};
function record(file) {
    const data=fs.readFileSync(path.join(root,file));
    hashes[file]=require('node:crypto').createHash('sha256').update(data).digest('hex');
    if(check && known[file] !== hashes[file]) throw Error('Review changed artwork: '+file);
    return data;
}
for(const icon of ['Division','Folded84','FourKeys','CEquals','TwinBars','Split84']) {
    const svg=record('Icons/Vectors/'+icon+'.svg');
    for(const n of [1024,256]) {
        const file=icon==='Division'
            ? (n===1024 ? 'AppIcon.png' : 'Sources/Calc84/Resources/Calc84Icon.png')
            : (n===1024 ? 'Icons/' : 'Sources/Calc84/Resources/Icons/')+icon+'.png';
        if (!check) {
            const {Resvg}=require('@resvg/resvg-js');
            const pixels=new Resvg(svg,{fitTo:{mode:'width',value:n}}).render().pixels;
            const rgb=new Uint8Array(n*(3*n+1));
            for(let y=0;y<n;y++)for(let x=0;x<n;x++){
                const src=(y*n+x)*4, dst=y*(3*n+1)+1+x*3;
                if(pixels[src+3]!==255) throw Error('Transparent pixel in '+icon);
                for(let channel=0;channel<3;channel++) rgb[dst+channel]=pixels[src+channel];
            }
            fs.writeFileSync(path.join(root,file),png(n,rgb,true));
        }
        const data=record(file);
        if(data.readUInt32BE(16)!==n || data.readUInt32BE(20)!==n || data[25]!==2)
            throw Error('Expected an opaque RGB export: '+file);
    }
}
if(!check) fs.writeFileSync(manifestPath,JSON.stringify(hashes,null,2)+'\n');
