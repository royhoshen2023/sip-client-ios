import json, sys
GREEN="#30D158"; RED="#FF453A"; ORANGE="#FF9F0A"; GRAY="#8E8E93"
def icon(name, color="currentColor", size=24):
    paths = {
     "keypad": "".join(f'<circle cx="{x}" cy="{y}" r="2.6" fill="{color}"/>' for y in (5,12,19) for x in (5,12,19)),
     "clock": f'<circle cx="12" cy="12" r="9.5" fill="{color}"/><path d="M12 6.5V12h4" stroke="#000" stroke-width="2" fill="none" stroke-linecap="round"/>',
     "people": f'<circle cx="12" cy="8" r="3.6" fill="{color}"/><path d="M5 20c0-4 3-6 7-6s7 2 7 6z" fill="{color}"/><circle cx="4.8" cy="10" r="2.4" fill="{color}" opacity=".7"/><circle cx="19.2" cy="10" r="2.4" fill="{color}" opacity=".7"/>',
     "person": f'<circle cx="12" cy="12" r="10" fill="{color}"/><circle cx="12" cy="9.5" r="3.6" fill="#000"/><path d="M5.6 18.4c1.4-2.4 3.7-3.6 6.4-3.6s5 1.2 6.4 3.6" stroke="#000" stroke-width="2.2" fill="none"/>',
     "phone": f'<path fill="{color}" d="M20.01 15.38c-1.23 0-2.42-.2-3.53-.56-.35-.12-.74-.03-1.01.24l-1.57 1.97c-2.83-1.35-5.48-3.9-6.89-6.83l1.95-1.66c.27-.28.35-.67.24-1.02-.37-1.11-.56-2.3-.56-3.53 0-.54-.45-.99-.99-.99H4.19C3.65 3 3 3.24 3 3.99 3 13.28 10.73 21 20.01 21c.71 0 .99-.63.99-1.18v-3.45c0-.54-.45-.99-.99-.99z"/>',
     "phonedown": f'<g transform="rotate(135 12 12)"><path fill="{color}" d="M20.01 15.38c-1.23 0-2.42-.2-3.53-.56-.35-.12-.74-.03-1.01.24l-1.57 1.97c-2.83-1.35-5.48-3.9-6.89-6.83l1.95-1.66c.27-.28.35-.67.24-1.02-.37-1.11-.56-2.3-.56-3.53 0-.54-.45-.99-.99-.99H4.19C3.65 3 3 3.24 3 3.99 3 13.28 10.73 21 20.01 21c.71 0 .99-.63.99-1.18v-3.45c0-.54-.45-.99-.99-.99z"/></g>',
     "in": f'<path d="M18 6L7 17M7 9v8h8" stroke="{color}" stroke-width="2.4" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
     "out": f'<path d="M6 18L17 7M9 7h8v8" stroke="{color}" stroke-width="2.4" fill="none" stroke-linecap="round" stroke-linejoin="round"/>',
     "del": f'<path d="M8 5h12a2 2 0 012 2v10a2 2 0 01-2 2H8l-6-7z" fill="{color}"/><path d="M11 9l6 6M17 9l-6 6" stroke="#000" stroke-width="2" stroke-linecap="round"/>',
     "search": f'<circle cx="10.5" cy="10.5" r="6" stroke="{color}" stroke-width="2.2" fill="none"/><path d="M15 15l5 5" stroke="{color}" stroke-width="2.2" stroke-linecap="round"/>',
     "mic": f'<rect x="9" y="3" width="6" height="11" rx="3" fill="{color}"/><path d="M6 11a6 6 0 0012 0M12 17v4" stroke="{color}" stroke-width="2" fill="none" stroke-linecap="round"/>',
    }
    return f'<svg width="{size}" height="{size}" viewBox="0 0 24 24">{paths[name]}</svg>'

STATUS = f'''<div class="status"><span>9:41</span><span class="sicons">
<svg width="18" height="12" viewBox="0 0 18 12"><rect x="0" y="8" width="3" height="4" rx="1" fill="#fff"/><rect x="5" y="5.5" width="3" height="6.5" rx="1" fill="#fff"/><rect x="10" y="3" width="3" height="9" rx="1" fill="#fff"/><rect x="15" y="0" width="3" height="12" rx="1" fill="#fff"/></svg>
<svg width="16" height="12" viewBox="0 0 16 12"><path d="M8 11.5l2.2-2.6a3.2 3.2 0 00-4.4 0z M2.6 5.6a7.8 7.8 0 0110.8 0l-1.5 1.7a5.5 5.5 0 00-7.8 0z M0 2.8a11.6 11.6 0 0116 0l-1.4 1.6a9.4 9.4 0 00-13.2 0z" fill="#fff"/></svg>
<svg width="27" height="13" viewBox="0 0 27 13"><rect x=".5" y=".5" width="23" height="12" rx="3.5" stroke="#fff" opacity=".4" fill="none"/><rect x="2" y="2" width="20" height="9" rx="2" fill="#fff"/><rect x="24.5" y="4.5" width="1.6" height="4" rx=".8" fill="#fff" opacity=".4"/></svg></span></div>'''

def tabbar(sel):
    items=[("keypad","Keypad"),("clock","Recents"),("people","Extensions"),("person","Account")]
    out='<div class="tabbar">'
    for i,(ic,label) in enumerate(items):
        on = i==sel
        c = "#0A84FF" if on else "#fff"
        badge = '<span class="badge">2</span>' if ic=="clock" else ''
        out += f'<div class="tab{" on" if on else ""}">{badge}{icon(ic,c,22)}<span style="color:{c}">{label}</span></div>'
    return out+'</div>'

def keypad():
    keys=[("1",""),("2","ABC"),("3","DEF"),("4","GHI"),("5","JKL"),("6","MNO"),("7","PQRS"),("8","TUV"),("9","WXYZ"),("*",""),("0","+"),("#","")]
    grid=''.join(f'<div class="key"><b{" class=star" if d=="*" else ""}>{d}</b>{f"<i>{l}</i>" if l else ""}</div>' for d,l in keys)
    return f'''{STATUS}
<div class="reg"><span class="dot" style="background:{GREEN}"></span>Registered</div>
<div class="number">204</div>
<div class="keys">{grid}</div>
<div class="callrow"><div class="ksp"></div><div class="call">{icon("phone","#fff",34)}</div><div class="ksp delk">{icon("del","#8E8E93",28)}</div></div>
{tabbar(0)}'''

def extensions():
    rows=[("201","Front Desk",GREEN,"Free",False),("202","Sales",RED,"On a call",False),("203","Support",ORANGE,"Ringing",False),
          ("204","Warehouse",GREEN,"Free",True),("205","Accounting",GREEN,"Free",False),("206","Manager",RED,"On a call",False),
          ("207","Reception 2",GRAY,"Offline",False),("208","Meeting Room",GREEN,"Free",False),("209","Workshop",RED,"On hold",False),
          ("210","Door Station",GREEN,"Free",False)]
    r=''.join(f'''<div class="row"><span class="dot big" style="background:{c}"></span><div class="rtext"><div><b>{n}</b> {nm}{' <span class="you">You</span>' if me else ''}</div><small>{st}</small></div>{"" if me else '<span class="rcall">'+icon("phone",GREEN,22)+'</span>'}</div>''' for n,nm,c,st,me in rows)
    return f'''{STATUS}<div class="title">Extensions</div>
<div class="searchf">{icon("search","#8E8E93",17)} Number or name</div>
<div class="sechead">10 EXTENSIONS · 5 FREE · 4 BUSY</div>
<div class="list">{r}</div>{tabbar(2)}'''

def recents():
    rows=[("Sales","202","in",True,"Missed","10:42"),("Front Desk","201","out",False,"3:12","10:15"),("Support","203","in",False,"0:47","09:58"),
          ("Door Station","210","in",True,"Missed","09:30"),("Manager","206","out",False,"12:05","Yesterday"),("Accounting","205","in",False,"1:26","Yesterday"),
          ("Workshop","209","out",False,"No answer","Friday"),("Meeting Room","208","in",False,"5:40","Friday"),("Front Desk","201","in",False,"2:03","Thursday")]
    r=''.join(f'''<div class="row"><span class="dir">{icon(d, RED if m else GRAY, 18)}</span><div class="rtext"><div class="{"miss" if m else ""}"><b>{nm}</b></div><small>{n} · {det}</small></div><small class="when">{w}</small></div>''' for nm,n,d,m,det,w in rows)
    return f'''{STATUS}<div class="navrow"><span></span><div class="seg"><span class="on">All</span><span>Missed</span></div><span class="navbtn">Clear</span></div>
<div class="title">Recents</div><div class="list plain">{r}</div>{tabbar(1)}'''

def account():
    def f(label,val,dim=False): return f'<div class="frow"><span class="{"ph" if dim else ""}">{val if val else label}</span></div>'
    return f'''{STATUS}<div class="title">Account</div>
<div class="fhead">STATUS</div><div class="form"><div class="frow"><span class="dot" style="background:{GREEN}"></span>&nbsp;Registered</div></div>
<div class="fhead">SIP ACCOUNT</div><div class="form">
{f("","204")}{f("","••••••••••")}{f("","pbx.example.com")}{f("","Warehouse")}{f("PBX web address (optional)","",True)}
<div class="frow between"><span>Transport</span><span class="ph">UDP ›</span></div></div>
<div class="form" style="margin-top:28px"><div class="frow blue">Save &amp; register</div><div class="frow red">Unregister</div></div>
{tabbar(3)}'''

def incoming():
    return f'''<div class="wall"></div>{STATUS}
<div class="inc"><div class="incsub">SipPhone Audio</div><div class="incname">Front Desk</div><div class="incsub">201</div></div>
<div class="incbtns"><div><div class="rb" style="background:{RED}">{icon("phonedown","#fff",38)}</div><span>Decline</span></div>
<div><div class="rb" style="background:{GREEN}">{icon("phone","#fff",36)}</div><span>Accept</span></div></div>'''

SCREENS=[("1-incoming","Answer PBX calls<br>from the Lock Screen",incoming),
         ("2-extensions","See who's free,<br>ringing or on a call",extensions),
         ("3-keypad","A familiar keypad<br>for every extension",keypad),
         ("4-recents","Never miss<br>a call",recents),
         ("5-account","Connect to MikoPBX<br>in a minute",account)]

CSS = open('style.css').read()
# (CSS width, CSS height, folder tag); rendered at 3x.
SIZES = ((440,956,"6.9"),(428,926,"6.5"),(402,874,"6.3"),(393,852,"6.1"))
def page(W,H,caption,body):
    return f'''<!doctype html><html><head><meta charset="utf-8"><style>
:root{{--W:{W}px;--H:{H}px}}
{CSS}</style></head><body><div class="canvas"><div class="cap">{caption}</div>
<div class="phone"><div class="screen"><div class="app">{body}</div></div><div class="island"></div></div></div></body></html>'''

for key,cap,fn in SCREENS:
    for W,H,tag in SIZES:
        open(f'{tag}-{key}.html','w').write(page(W,H,cap,fn()))
print("ok")
