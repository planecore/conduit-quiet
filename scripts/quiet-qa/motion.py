#!/usr/bin/env python3
"""motion.py <numbers from frames diff> [pixels to a point, 3]: each stretch of motion, how far it went, and how often it turned back."""
import sys
rows=[l.rstrip('\n').split('\t') for l in open(sys.argv[1])][1:]
sc=float(sys.argv[2]) if len(sys.argv)>2 else 3.0
F=[dict(i=int(r[0]),t=float(r[1]),dt=float(r[2]),all=float(r[3]),top=float(r[4]),mid=float(r[5]),bot=float(r[6]),dy=int(r[7]),fit=float(r[8]),luma=float(r[9])) for r in rows]
print(f"frames {len(F)} dur {F[-1]['t']:.2f}s")
# long gaps between frames while something was changing (hitches): dt > 0.1 with change before and after
ep=[];cur=None
for f in F:
    active=f['all']>0.004
    if active:
        if cur is None or f['t']-cur['t1']>0.25: 
            if cur: ep.append(cur)
            cur=dict(t0=f['t'],t1=f['t'],i0=f['i'],i1=f['i'],sum=0,up=0,down=0,rev=0,last=0,maxall=0,n=0,maxdt=0,blank=0,dys=[])
        cur['t1']=f['t'];cur['i1']=f['i'];cur['n']+=1;cur['maxall']=max(cur['maxall'],f['all'])
        if cur['n']>1: cur['maxdt']=max(cur['maxdt'],f['dt'])
        if f['dy']!=0:
            cur['sum']+=f['dy'];cur['dys'].append(f['dy'])
            if f['dy']>0: cur['down']+=f['dy']
            else: cur['up']-=f['dy']
            s=1 if f['dy']>0 else -1
            if cur['last'] and s!=cur['last']: cur['rev']+=1
            cur['last']=s
if cur: ep.append(cur)
for e in ep:
    print(f"ep f{e['i0']}-{e['i1']} t={e['t0']:.2f}-{e['t1']:.2f} ({e['t1']-e['t0']:.2f}s, {e['n']} fr) maxchg={e['maxall']:.2f} net={e['sum']/sc:+.0f}pt down={e['down']/sc:.0f} up={e['up']/sc:.0f} reversals={e['rev']} maxgap={e['maxdt']*1000:.0f}ms")
