"""Carrusel editorial CMV_Insight — 5 láminas 4:5 (1080x1350 CSS, exporta 2160x2700 PNG)."""
import sys, os
import json

NAVY, WARM, GOLD = "#0F1E2E", "#F7F6F2", "#C9A96E"

DOOR = f"""<svg viewBox="0 0 160 260" width="170" height="276" fill="none" stroke="{GOLD}" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
<path d="M14 250 V26 Q14 10 30 10 H130 Q146 10 146 26 V250"/>
<path d="M4 250 H156"/>
<path d="M34 250 V34 H126 V250"/>
<path d="M34 34 L92 50 V236 L34 250"/>
<circle cx="80" cy="146" r="3.6"/>
<path d="M104 120 H118 M104 132 H114" opacity=".55"/>
</svg>"""

BALANCE = f"""<svg viewBox="0 0 240 170" width="230" height="163" fill="none" stroke="{GOLD}" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
<circle cx="120" cy="16" r="5"/>
<path d="M120 21 V150 M84 156 H156 M98 150 H142"/>
<path d="M30 40 H210"/>
<path d="M44 40 L16 100 M44 40 L72 100 M8 100 Q44 128 80 100 Z"/>
<path d="M196 40 L168 100 M196 40 L224 100 M160 100 Q196 128 232 100 Z"/>
</svg>"""

CSS = f"""
*{{margin:0;padding:0;box-sizing:border-box}}
body{{width:1080px;height:1350px;font-family:'Inter',sans-serif;-webkit-font-smoothing:antialiased;
font-feature-settings:'ss01','cv11';}}
.s{{position:relative;width:1080px;height:1350px;overflow:hidden;padding:120px 110px 0 120px}}
.dark{{background:radial-gradient(120% 90% at 85% 10%,#16293D 0%,{NAVY} 55%,#0A1520 100%);color:#fff}}
.dark .tex{{position:absolute;inset:0;opacity:.07;
background-image:linear-gradient(30deg,transparent 49.6%,#C9A96E 49.6%,#C9A96E 50.4%,transparent 50.4%),
linear-gradient(150deg,transparent 49.6%,#C9A96E 49.6%,#C9A96E 50.4%,transparent 50.4%);
background-size:180px 104px}}
.dark .vig{{position:absolute;inset:0;background:linear-gradient(180deg,rgba(10,21,32,0) 40%,rgba(10,21,32,.65) 100%)}}
.light{{background:{WARM};color:{NAVY}}}
.light .grid{{position:absolute;inset:0;opacity:.55;
background-image:linear-gradient(rgba(15,30,46,.045) 1px,transparent 1px),linear-gradient(90deg,rgba(15,30,46,.045) 1px,transparent 1px);
background-size:54px 54px}}
.light .bar{{position:absolute;left:56px;top:120px;bottom:150px;width:6px;background:{NAVY}}}
.c{{position:relative;z-index:2;height:100%;display:flex;flex-direction:column}}
.tag{{font-size:24px;font-weight:600;letter-spacing:.32em;color:{GOLD};display:flex;align-items:center;gap:22px}}
.tag:after{{content:'';width:84px;height:2px;background:{GOLD};opacity:.8}}
.num{{font-size:30px;font-weight:600;letter-spacing:.12em;color:{GOLD};display:flex;align-items:center;gap:22px}}
.num:after{{content:'';width:84px;height:2px;background:{GOLD};opacity:.8}}
h1{{font-weight:800;letter-spacing:-.025em;line-height:1.04}}
.cover h1{{font-size:96px;max-width:700px;margin-top:auto}}
.cover .sub{{font-size:40px;font-weight:300;line-height:1.3;color:#E2E8F0;max-width:640px;margin-top:44px}}
.rule{{width:72px;height:3px;background:{GOLD};margin-top:56px}}
.dev h1{{font-size:78px;margin-top:auto;max-width:820px}}
.dev .body{{font-size:38px;line-height:1.45;margin-top:52px;max-width:800px;font-weight:300}}
.light .body{{color:#334155;font-weight:400}}
.dark .body{{color:#E2E8F0}}
.close h1{{font-size:80px;margin-top:auto;max-width:840px}}
.close .sub{{font-size:38px;font-weight:300;line-height:1.42;color:#E2E8F0;max-width:780px;margin-top:44px}}
.icon-door{{position:absolute;right:110px;top:250px;z-index:2}}
.icon-bal{{margin-top:70px}}
.gold{{color:{GOLD}}}
.spacer{{height:300px;flex:0 0 auto}}
.foot{{position:absolute;left:120px;right:110px;bottom:70px;z-index:3;display:flex;justify-content:space-between;align-items:center;
font-size:22px;letter-spacing:.14em;font-weight:500;padding-top:26px}}
.dark .foot{{color:#E2E8F0;border-top:1px solid rgba(201,169,110,.35)}}
.light .foot{{color:#334155;border-top:1px solid rgba(15,30,46,.18)}}
.foot .brand{{font-weight:700;letter-spacing:.06em}}
.dark .foot .brand{{color:#fff}} .light .foot .brand{{color:{NAVY}}}
.foot .pg .ar{{color:{GOLD};margin-left:14px;font-weight:400}}
"""

def foot(i):
    ar = '<span class="ar">→</span>' if i < 5 else ''
    return f'<div class="foot"><span class="brand">CMV_Insight</span><span class="pg">{i:02d} / 05{ar}</span></div>'

def slide(i, d):
    dark = i % 2 == 1
    bg = '<div class="tex"></div><div class="vig"></div>' if dark else '<div class="grid"></div><div class="bar"></div>'
    cls = 'dark' if dark else 'light'
    if i == 1:
        inner = f'''<div class="tag">{d["tag"]}</div><h1>{d["h"]}</h1><div class="sub">{d["sub"]}</div><div class="rule"></div><div class="spacer"></div>'''
        extra, kind = f'<div class="icon-door">{DOOR}</div>', 'cover'
    elif i == 5:
        inner = f'''<div class="tag">{d["tag"]}</div><h1>{d["h"]}</h1><div class="sub">{d["sub"]}</div><div class="icon-bal">{BALANCE}</div><div style="height:250px;flex:0 0 auto"></div>'''
        extra, kind = '', 'close'
    else:
        inner = f'''<div class="num">{i:02d}</div><h1>{d["h"]}</h1><div class="body">{d["body"]}</div><div class="rule"></div><div class="spacer"></div>'''
        extra, kind = '', 'dev'
    return f'''<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><style>{CSS}</style></head>
<body><div class="s {cls} {kind}">{bg}{extra}<div class="c">{inner}</div>{foot(i)}</div></body></html>'''

VERSIONES = {
 "primera_persona": [
  {"tag":"REFLEXIÓN","h":"No le cerré la puerta al amor.","sub":"Solo le puse portero a mi energía."},
  {"h":"No es contradicción, es madurez.","body":"Cuando aprendí a estar bien conmigo mismo, las inconsistencias y las ganas a medias empezaron a agotarme más de lo que me ilusionaban."},
  {"h":"Dejé de negociar a&nbsp;la&nbsp;baja.","body":"Desear un amor sano y recíproco no choca con negarme a descifrar intenciones ajenas o señales ambiguas."},
  {"h":"Mi casa ya está en&nbsp;orden.","body":"Disfrutar mi propia compañía no me vuelve frío: me vuelve exigente con quien de verdad suma calma."},
  {"tag":"CONCLUSIÓN","h":"Mi paz no es un «plan&nbsp;B». <span class='gold'>Es el estándar.</span>","sub":"Si llega alguien que sume, bienvenido. Y si no, también estoy completo."},
 ],
 "tercera_persona": [
  {"tag":"REFLEXIÓN","h":"No le cerró la puerta al amor.","sub":"Solo le puso portero a su energía."},
  {"h":"No es contradicción, es madurez.","body":"Cuando alguien aprende a estar bien consigo mismo, las inconsistencias y las ganas a medias agotan más de lo que ilusionan."},
  {"h":"Dejó de negociar a&nbsp;la&nbsp;baja.","body":"Desear un amor sano y recíproco no choca con su decisión de no descifrar intenciones ajenas ni señales ambiguas."},
  {"h":"Su casa ya está en&nbsp;orden.","body":"Disfrutar su propia compañía no apaga su calidez: eleva su exigencia con quien de verdad suma calma."},
  {"tag":"CONCLUSIÓN","h":"Su paz no es un «plan&nbsp;B». <span class='gold'>Es el estándar.</span>","sub":"Si llega alguien que sume, bienvenido. Y si no, su vida ya está completa."},
 ],
}
NOMBRES = ["01_portada","02_desarrollo","03_desarrollo","04_desarrollo","05_cierre"]

if __name__ == "__main__":
    out = sys.argv[1]; jobs=[]
    for ver, slides in VERSIONES.items():
        os.makedirs(f"{out}/{ver}", exist_ok=True)
        for i, d in enumerate(slides, 1):
            h=f"{out}/{ver}/_{i}.html"; open(h,"w").write(slide(i,d))
            jobs.append([h, f"{out}/{ver}/{NOMBRES[i-1]}.png"])
    json.dump(jobs, open("jobs.json","w"))
