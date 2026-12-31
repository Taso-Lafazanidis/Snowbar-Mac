"""Compile local OpenSkiData GeoJSON inputs into an indexed offline atlas.
Derived database © OpenStreetMap contributors and OpenSkiData sources, ODbL 1.0.
See docs/TRAILS.md. No network requests. Requires the line-oriented GeoJSON export.
"""
from collections import defaultdict
import json,math,zlib,pathlib,sys
from statistics import mean
source=pathlib.Path(sys.argv[1] if len(sys.argv)>1 else '.build/map-source')
areas=defaultdict(list)
names={}
builtin={'Whiteface Mountain Ski Center':'whiteface','Killington Resort':'killington','Hunter Mountain':'hunter','Belleayre Mountain Ski Center':'belleayre'}
def encode(obj):
    return json.dumps(obj,ensure_ascii=False,separators=(',',':')).encode('utf8')
for kind in ['runs','lifts']:
    with (source/(kind+'.geojson')).open('rb') as f:
        for line in f:
            if not line.startswith(b'{"geometry"'): continue
            obj=json.loads(line.rstrip(b'\r\n,'))
            p=obj['properties']
            if p.get('status')!='operating': continue
            lift=kind=='lifts'
            if not lift and not {'downhill','snow_park'}.intersection(p['uses']):continue
            geo=obj['geometry']
            if geo['type'] not in ('LineString','Polygon'):continue
            pts=geo['coordinates']
            polygon=geo['type']=='Polygon'
            if polygon: pts=pts[0]
            if len(pts)<2:continue
            for area in p['skiAreas']:
                a=area['properties']
                if a.get('status')!='operating' or not a.get('name'):continue
                key=a['id']
                names[key]=a['name']
                grade='lift' if lift else p.get('difficulty') or 'unknown'
                name=(p.get('name') or p.get('ref') or '').strip()
                areas[key].append((name,grade,polygon,pts))
    print(kind,len(areas),flush=True)
index=[]
out=pathlib.Path('Resources')
with (out/'Trails.pack').open('wb') as f:
    for key,lines in sorted(areas.items()):
        if not any(r[1]!='lift' for r in lines): continue
        points=[p for _,_,_,pts in lines for p in pts]
        lat=mean(p[1] for p in points);lon=mean(p[0] for p in points)
        k=111195*math.cos(math.radians(lat))
        def xyz(p):
            return round((p[0]-lon)*k),round((p[1]-lat)*111195),round(p[2]) if len(p)>2 and p[2]!=None else 0
        # Rotate each map to put the high end of its terrain toward the top.
        # Use mean downhill bearing, then keep the plan view to scale.
        vx=vy=0
        for name,grade,polygon,pts in lines:
            ax,ay,az=xyz(pts[0]);bx,by,bz=xyz(pts[-1])
            if abs(az-bz)<4:continue
            sign=1 if az>bz else -1
            vx+=(ax-bx)*sign;vy+=(ay-by)*sign
        angle=math.atan2(vx,vy)
        c=math.cos(angle);s=math.sin(angle)
        def project(p):
            x,y,z=xyz(p)
            return [round(x*c-y*s),-round(y*c+x*s),z]
        paths=[]
        for name,grade,polygon,pts in lines:
            coords=[]
            for p in pts:
                q=project(p)
                if not coords or q[:2]!=coords[-1][:2]: coords.append(q)
            if len(coords)>1: paths.append(dict(name=name,grade=grade,area=polygon,points=coords))
        if not paths: continue
        raw=encode(dict(north=-angle,paths=paths))
        compressed=zlib.compress(raw,9)[2:-4]
        entry=dict(id=key,name=names[key],lat=round(lat,5),lon=round(lon,5),offset=f.tell(),size=len(compressed),length=len(raw))
        if names[key] in builtin and -76<lon<-71 and 42<lat<45:
            entry['resort']=builtin[names[key]]
            print(entry['resort'],len(paths),len(set(p['name'] for p in paths if p['name'] and p['grade']!='lift')),len([p for p in paths if p['grade']=='lift']))
        index.append(entry)
        f.write(compressed)
assert len([a for a in index if 'resort' in a])==4
(out/'Trails.json').write_bytes(encode(index))
print(len(index),'areas')
