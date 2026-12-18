#!/usr/bin/env python3
"""Compose App Store screenshots: compose.py -> $S/mk/out/NN_name.png (1290x2796)."""
import json, os, subprocess, sys, html
S=os.path.dirname(os.path.abspath(__file__)); W,H=1290,2796
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
CSS="""
@font-face{font-family:SFX;src:url(file:///System/Library/Fonts/SFNS.ttf);font-weight:100 1000;font-stretch:30% 150%}
*{box-sizing:border-box;margin:0;padding:0}
html,body{width:WWpx;height:HHpx;overflow:hidden}
body{font-family:SFX,-apple-system,sans-serif;background:var(--bg);color:var(--fg);position:relative}
body.paper{--bg:#F4F3EF;--fg:#0B0B0C;--soft:#6B6A66;--tick:#0B0B0C;--todo:#CFCDC5;--bezel:#0B0B0C}
body.ink{--bg:#0B0B0C;--fg:#F4F3EF;--soft:#A3A29C;--tick:#F4F3EF;--todo:#3A3A3C;--bezel:#2A2A2D}
body.green{--bg:#0A7D48;--fg:#FFFFFF;--soft:#CDEBDC;--tick:#FFFFFF;--todo:#3F9C70;--bezel:#06321D}
.rule{position:absolute;left:96px;top:150px;display:flex;gap:13px;align-items:flex-end;height:74px}
.rule i{width:9px;height:40px;border-radius:5px;background:var(--tick)}
.rule i:nth-child(5n){height:70px}
.rule i.here{background:#3BD671}.paper .rule i.here{background:#0A7D48}.green .rule i.here{background:#fff}
.rule i.todo{background:var(--todo)}
h1{position:absolute;left:92px;right:40px;top:268px;white-space:nowrap;font-size:176px;line-height:.9;font-weight:800;letter-spacing:-3px;font-variation-settings:"wdth" 62,"wght" 800,"opsz" 96}
p.sub{position:absolute;left:100px;right:110px;top:calc(268px + var(--h1h));font-size:58px;line-height:1.18;font-weight:500;color:var(--soft);letter-spacing:-.5px}
.phone{position:absolute;left:50%;transform:translateX(-50%);top:var(--ptop);width:986px;padding:22px;border-radius:142px;background:var(--bezel);box-shadow:0 60px 140px rgba(0,0,0,.28),0 0 0 3px rgba(255,255,255,.06) inset}
.phone img{display:block;width:100%;border-radius:120px}
.big{position:absolute;left:96px;right:96px;top:980px}
.big li{list-style:none;font-size:66px;line-height:1.1;font-weight:650;padding:44px 0 44px 120px;border-top:3px solid var(--todo);position:relative;letter-spacing:-1px}
.big li:last-child{border-bottom:3px solid var(--todo)}
.big li::before{content:"";position:absolute;left:10px;top:66px;width:52px;height:26px;border-left:11px solid #3BD671;border-bottom:11px solid #3BD671;transform:rotate(-45deg);border-radius:3px}
.foot{position:absolute;left:96px;right:96px;bottom:150px;font-size:50px;color:var(--soft);line-height:1.25}
""".replace("WW",str(W)).replace("HH",str(H))
def rule(n=24,here=19):
    return '<div class="rule">'+''.join('<i class="%s"></i>'%('here' if i==here else 'todo' if i>here else '') for i in range(n))+'</div>'
def page(c):
    lines=c["title"].count("<br>")+1
    h1h=lines*159+44
    sublines=c.get("sublines",2) if c.get("sub") else 0
    ptop=268+h1h+sublines*69+70
    body=rule(c.get("ticks",24),c.get("here",19))+'<h1>%s</h1>'%c["title"]
    if c.get("sub"): body+='<p class="sub">%s</p>'%c["sub"]
    if c.get("screen"): body+='<div class="phone"><img src="file://%s/%s"></div>'%(os.environ.get("SCREENS",S+"/screens"),c["screen"])
    if c.get("list"): body+='<ul class="big">'+''.join('<li>%s</li>'%x for x in c["list"])+'</ul>'
    if c.get("foot"): body+='<div class="foot">%s</div>'%c["foot"]
    return '<!doctype html><meta charset="utf-8"><style>%s</style><body class="%s" style="--h1h:%dpx;--ptop:%dpx">%s</body>'%(CSS,c.get("theme","paper"),h1h,ptop,body)
OUT=os.environ.get("OUT","out")
cards=json.load(open(os.path.join(S,"cards.json")))
only=sys.argv[1:] 
for i,c in enumerate(cards,1):
    name="%02d_%s"%(i,c["name"])
    if only and name not in only and c["name"] not in only: continue
    hp=os.path.join(S,OUT,name+".html"); open(hp,"w").write(page(c))
    out=os.path.join(S,OUT,name+".png")
    subprocess.run([CHROME,"--headless=new","--disable-gpu","--hide-scrollbars","--allow-file-access-from-files","--user-data-dir="+os.path.join(S,"chrome"),"--force-device-scale-factor=1","--window-size=%d,%d"%(W,H),"--screenshot="+out,"file://"+hp],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=120)
    print(out)
