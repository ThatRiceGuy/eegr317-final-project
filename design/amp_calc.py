# Set C CS amplifier: bias solve, hand calculations and nodal AC check.
# Device model = local quadratic fit of logs/sweep_fast/run2 points around 1.5 mA.
# Run: py design/amp_calc.py
import numpy as np, math
# measured device near 1.5 mA (fast sweep run2), local quadratic I(V)
d=[(1489,404),(1534,719),(1576,1160),(1614,1752),(1649,2516)]
v=np.array([a for a,b in d])/1e3; i=np.array([b for a,b in d])/1e6
c=np.polyfit(v,i,2)
Id=lambda vgs: np.polyval(c,vgs)
gmf=lambda vgs: 2*c[0]*vgs+c[1]
VDD=4.82; RG1=220e3; RG2=240e3; RS=628; RD=560; RL=5e3; Rsig=4.7e3
VG=VDD*RG2/(RG1+RG2); RG=RG1*RG2/(RG1+RG2)
# solve VG = VGS + Id*RS
lo,hi=1.45,VG
for _ in range(100):
    m=(lo+hi)/2
    if m+Id(m)*RS>VG: hi=m
    else: lo=m
VGS=m; ID=Id(VGS); gm=gmf(VGS); VS=ID*RS; VD=VDD-ID*RD
print(f"VG={VG:.4f} RG={RG/1e3:.2f}k VGS={VGS:.4f} ID={ID*1e3:.4f}mA VS={VS:.4f} VD={VD:.4f} VDS={VD-VS:.3f} Vov_eff={VGS-1.495:.3f}")
print(f"gm={gm*1e3:.2f}mS gm/ID={gm/ID:.2f}")
# sensitivities
print("dID/dVG = %.1f uA per 10 mV"%(0.01/(RS+1/gm)*1e6))
print("dID for Vt +-50mV = %.0f uA"%(0.05/(RS+1/gm)*1e6))
RLp=RD*RL/(RD+RL); att=RG/(RG+Rsig)
Av=-gm*RLp*att
print(f"RL'={RLp:.1f} att={att:.4f} Av_mid={Av:.3f}")
# square-law comparison
Kn=0.227281; Vt=1.495
print("square law @VGS: ID=%.3f mA; design VGS for 1.5mA=%.4f gm=%.2f mS"%(0.5*Kn*(VGS-Vt)**2*1e3, Vt+math.sqrt(3e-3/Kn), math.sqrt(2*Kn*1.5e-3)*1e3))
print("square-law gm/ID=2/Vov=%.1f"%(2/math.sqrt(3e-3/Kn)))
# fL short-circuit time constants
CC1=1e-6; CC2=10e-6; CS=57e-6; Cx=680e-12   # C_gd,ext gate-drain (spec Part A)
R1=Rsig+RG; R2=RD+RL; R3=RS*(1/gm)/(RS+1/gm)
f1=1/(2*math.pi*R1*CC1); f2=1/(2*math.pi*R2*CC2); f3=1/(2*math.pi*R3*CS)
print(f"R_C1={R1/1e3:.1f}k f1={f1:.2f}  R_C2={R2:.0f} f2={f2:.2f}  R_CS={R3:.2f} f3={f3:.2f}  sum={f1+f2+f3:.2f}  CSzero={1/(2*math.pi*RS*CS):.2f}")
# fH: Miller calculation, C_gd,tot = intrinsic + C_gd,ext
Cgs=16e-12; Cgd=4e-12
Rin=Rsig*RG/(Rsig+RG)
M=1+gm*RLp
Ctot=Cgs+(Cgd+Cx)*M
print(f"Miller factor={M:.2f}  Cgd_ext needed={((1/(2*math.pi*Rin*6e3))-Cgs)/M*1e12-4:.1f} pF")
print(f"Rsig||RG={Rin:.1f}  Ctot={Ctot*1e9:.4f}nF  fH={1/(2*math.pi*Rin*Ctot):.1f}")
print("needed Ctot for 6k: %.3f nF"%(1/(2*math.pi*Rin*6e3)*1e9))
# exact nodal AC sweep
def H(f,ro=np.inf,Cgd=Cgd,Cx=Cx,CS=CS,CC1=CC1,CC2=CC2):
    s=2j*math.pi*f
    # nodes: a(after Rsig), g, s, d, o ; source vin=1
    Y=np.zeros((5,5),complex); b=np.zeros(5,complex)
    def adm(n1,n2,y):
        for n in (n1,n2):
            if n is not None: Y[n,n]+=y
        if n1 is not None and n2 is not None: Y[n1,n2]-=y; Y[n2,n1]-=y
    a,g,sn,dn,o=range(5)
    adm(a,None,1/Rsig); b[a]+=1/Rsig
    adm(a,g,s*CC1); adm(g,None,1/RG); adm(g,sn,s*Cgs); adm(g,dn,s*(Cgd+Cx))
    adm(sn,None,1/RS+s*CS); adm(dn,None,1/RD); adm(dn,o,s*CC2); adm(o,None,1/RL)
    if ro!=np.inf: adm(dn,sn,1/ro)
    # VCCS gm*(vg-vs) from d to s
    Y[dn,g]+=gm; Y[dn,sn]-=gm; Y[sn,g]-=gm; Y[sn,sn]+=gm
    return np.linalg.solve(Y,b)[o]
def bw(**k):
    fs=np.logspace(-1,7,20000); m=np.abs([H(f,**k) for f in fs])
    pk=m.max(); i=m.argmax(); amid=abs(H(math.sqrt(50*6000),**k))
    lo=fs[:i][m[:i]<amid/math.sqrt(2)][-1]; hi=fs[i:][m[i:]<amid/math.sqrt(2)][0]
    return amid,lo,hi
for lab,k in [("nominal",{}),("ro=50k",{"ro":50e3}),("Cgd=10p",{"Cgd":10e-12}),("CS-20%",{"CS":57e-6*0.8}),("CS+20%",{"CS":57e-6*1.2}),("Cgd_ext removed",{"Cx":0.0})]:
    print(lab, "Av=%.3f fL=%.1f fH=%.0f"%bw(**k))
