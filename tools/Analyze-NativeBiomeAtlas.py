#!/usr/bin/env python3
"""Offline Alpha-38 export reader; Python 3.9+, standard library only.
Outputs a technical SVG, replay CSV, and JSON summary. No plugin/config edits.
"""
import argparse
import csv
import html
import json
import math
from collections import Counter
from pathlib import Path

HEADER = ['aetherclime-native-geometry-v1','type','formId','worldspace','editorId',
          'profile','biome','role','incomplete','polygon','vertex','x','y']
BROAD = {'broad', 'no-precip-variant'}
ROLES = BROAD | {'local-override','unclassified'}
COLORS = {'pine-forest':'#46764d','alpine':'#a2a4a7','coastal':'#518eb4',
          'snow':'#b0d9eb','volcanic-tundra':'#c77547','marsh':'#688b77',
          'reach':'#9f826c','fall-forest':'#d5a44d','tundra':'#a8ad64'}


def number(s):
    n = int(s, 0) if s.startswith(('0x','0X')) else int(s)
    if not 0 <= n <= 0xffffffff:
        raise ValueError('ID outside uint32 range')
    return n


def coordinate(s):
    n = float(s)
    if not math.isfinite(n) or abs(n) > 1e7:
        raise ValueError('invalid coordinate')
    return n


def read_geometry(path):
    if path.stat().st_size > 64*1024*1024:
        raise ValueError('export exceeds input size limit')
    records = {}
    ended = False
    vertices = polygons = 0
    with path.open('r', encoding='utf-8-sig', newline='') as f:
        rows = csv.reader(f, strict=True)
        if next(rows, None) != HEADER:
            raise ValueError('unexpected native geometry schema')
        for row in rows:
            if len(row) != len(HEADER) or row[0] or ended:
                raise ValueError('malformed or trailing geometry row')
            _, kind, fid, world, editor, profile, biome, role, incomplete, poly, vertex, x, y = row
            if kind == 'end':
                if any(row[2:]):
                    raise ValueError('malformed export footer')
                ended = True
            elif kind == 'record':
                fid, world = number(fid), number(world)
                if not fid or fid in records or len(records) >= 512 or role not in ROLES or incomplete not in ('0','1') or any(row[9:]):
                    raise ValueError('malformed/duplicate record or record limit exceeded')
                if role in BROAD and biome not in COLORS:
                    raise ValueError('unknown broad biome')
                records[fid] = dict(id=fid, worldspace=world, editorId=editor, profile=profile,
                                    biome=biome, role=role, incomplete=incomplete=='1', polygons=[])
            elif kind == 'vertex':
                if any(row[3:9]):
                    raise ValueError('unexpected vertex fields')
                fid = number(fid)
                if fid not in records:
                    raise ValueError('vertex without record')
                p = records[fid]['polygons']
                i, j = int(poly), int(vertex)
                if i==len(p) and j==0:
                    p.append([]); polygons += 1
                if not 0 <= i < len(p) or i != len(p)-1 or j!=len(p[i]) or j>=8192:
                    raise ValueError('invalid polygon or vertex sequence')
                p[i].append((coordinate(x),coordinate(y))); vertices += 1
                if polygons>4096 or vertices>262144:
                    raise ValueError('geometry limit exceeded')
            else:
                raise ValueError('unrecognized row type')
    if not ended or not records:
        raise ValueError('incomplete or empty geometry export')
    for r in records.values():
        for p in r['polygons']:
            if len(p)<3 or abs(sum(a[0]*b[1]-b[0]*a[1] for a,b in zip(p,p[1:]+p[:1])))<.01:
                raise ValueError('invalid polygon in validated export')
        if (not r['polygons'] or not r['worldspace']) and not r['incomplete']:
            raise ValueError('record missing geometry/worldspace without incomplete marker')
    return list(records.values())


def relation(polygon, x, y):
    inside = False
    a = polygon[-1]
    for b in polygon:
        dx,dy=b[0]-a[0],b[1]-a[1]
        l2=dx*dx+dy*dy
        t=min(1,max(0,((x-a[0])*dx+(y-a[1])*dy)/l2)) if l2 else 0
        if math.hypot(x-(a[0]+t*dx),y-(a[1]+t*dy)) <= .01:
            return 'boundary'
        if (a[1]>y)!=(b[1]>y) and x<a[0]+(y-a[1])*(b[0]-a[0])/(b[1]-a[1]):
            inside=not inside
        a=b
    return 'inside' if inside else 'outside'


def query(records, world, x, y):
    if not world:
        raise ValueError('query requires a known worldspace')
    biomes=set(); containing=[]; local=[]; boundary=False; incomplete=False; unknown=[]
    for r in records:
        if r['worldspace'] != world:
            continue
        rels = {relation(p,x,y) for p in r['polygons']}
        inside='inside' in rels; on_edge='boundary' in rels
        if r['role'] in BROAD:
            incomplete |= r['incomplete']
            boundary |= on_edge
            if inside:
                biomes.add(r['biome']); containing.append(r['id'])
        elif inside or on_edge:
            (local if r['role']=='local-override' else unknown).append(r['id'])
    status = ('incomplete-biome-geometry' if incomplete else 'conflicting-biomes' if len(biomes)>1
              else 'biome-boundary' if boundary else 'unique-biome' if biomes else 'no-biome-coverage')
    return dict(status=status, biome=next(iter(biomes)) if status=='unique-biome' else '',
                containingBiomes=','.join(sorted(biomes)), broadIds=','.join(f'{i:08X}' for i in containing),
                localIds=','.join(f'{i:08X}' for i in local), unclassifiedIds=','.join(f'{i:08X}' for i in unknown))


def read_replay(path, records, world):
    with path.open('r', encoding='utf-8-sig', newline='') as f:
        reader=csv.DictReader(f)
        if reader.fieldnames!=['label','worldspace','x','y','observed','expectedBiome']:
            raise ValueError('unexpected replay schema')
        result=[]
        for row in reader:
            if len(result)>=10000:
                raise ValueError('replay point limit exceeded')
            w=number(row['worldspace'])
            if w!=world:
                continue
            x,y=coordinate(row['x']),coordinate(row['y'])
            q=query(records,w,x,y)
            expected=row['expectedBiome']
            result.append(dict(row, **q, expectation=('match' if q['biome']==expected else 'review') if expected else 'not-specified'))
        return result


def write_map(path, records, replay, world):
    rs=[r for r in records if r['worldspace']==world and r['worldspace'] and r['polygons']]
    points=[p for r in rs if r['role'] in BROAD for poly in r['polygons'] for p in poly]
    if not points:
        points=[p for r in rs for poly in r['polygons'] for p in poly]
    points += [(float(r['x']),float(r['y'])) for r in replay]
    if not points:
        raise ValueError('no geometry or samples in selected worldspace')
    minx,maxx=min(p[0] for p in points),max(p[0] for p in points)
    miny,maxy=min(p[1] for p in points),max(p[1] for p in points)
    span=max(maxx-minx,maxy-miny,1); margin=span*.045
    minx-=margin;maxx+=margin;miny-=margin;maxy+=margin
    scale=min(850/(maxx-minx),700/(maxy-miny))
    w,h=(maxx-minx)*scale,(maxy-miny)*scale
    ox,oy=90+(850-w)/2,110+(700-h)/2
    def xy(p): return ox+(p[0]-minx)*scale,oy+(maxy-p[1])*scale
    def esc(s): return html.escape(str(s),quote=True)
    out=['<svg xmlns="http://www.w3.org/2000/svg" width="1250" height="910" viewBox="0 0 1250 910">',
         '<rect width="1250" height="910" fill="#f4f3ee"/>',
         '<g font-family="Arial,sans-serif" fill="#243037">',
         '<text x="45" y="45" font-size="28" font-weight="bold">Aetherclime | Native biome geometry</text>',
         f'<text x="45" y="72" font-size="15">Alpha-38 • worldspace 0x{world:08X} • raw Skyrim coordinates, not terrain or hold boundaries</text>',
         f'<defs><clipPath id="plot"><rect x="{ox:.2f}" y="{oy:.2f}" width="{w:.2f}" height="{h:.2f}"/></clipPath></defs>',
         f'<rect x="{ox:.2f}" y="{oy:.2f}" width="{w:.2f}" height="{h:.2f}" fill="#fff" stroke="#85929a"/>']
    for n in range(6):
        x=ox+n*w/5;y=oy+n*h/5
        out += [f'<path d="M{x:.2f} {oy:.2f} V{oy+h:.2f} M{ox:.2f} {y:.2f} H{ox+w:.2f}" stroke="#d9dad7" stroke-dasharray="3 4"/>',
                f'<text x="{x:.2f}" y="{oy+h+18:.2f}" font-size="11" text-anchor="middle">{minx+n*(maxx-minx)/5:,.0f}</text>',
                f'<text x="{ox-9:.2f}" y="{y+4:.2f}" font-size="11" text-anchor="end">{maxy-n*(maxy-miny)/5:,.0f}</text>']
    out.append('<g clip-path="url(#plot)">')
    for r in sorted(rs,key=lambda r:0 if r['role'] in BROAD else 1):
        broad=r['role'] in BROAD
        color=COLORS.get(r['biome'],'#555b64') if broad else '#555b64'
        for poly in r['polygons']:
            coords=' '.join(f'{x:.2f},{y:.2f}' for x,y in map(xy,poly))
            opacity='.38' if r['role']=='broad' else '.16' if broad else '0'
            dash='none' if r['role']=='broad' else '6 4' if broad or r['role']=='local-override' else '2 5'
            label=r["editorId"] or "0x%08X" % r["id"]
            out.append(f'<polygon points="{coords}" fill="{color}" fill-opacity="{opacity}" fill-rule="evenodd" stroke="{color}" stroke-width="1.2" stroke-dasharray="{dash}"><title>{esc(label)} | {esc(r["role"])} | {esc(r["biome"])}</title></polygon>')
    for i,r in enumerate(replay,1):
        x,y=xy((float(r['x']),float(r['y'])))
        color='#d62728' if r['status']!='unique-biome' else '#243037'
        out.append(f'<circle cx="{x:.2f}" cy="{y:.2f}" r="4.3" fill="{color}" stroke="white" stroke-width="1.1"><title>{i}: {esc(r["label"])} | {esc(r["status"])} {esc(r["biome"])}</title></circle>')
    out.append('</g>')
    out += ['<text x="995" y="118" font-size="18" font-weight="bold">Biome footprints</text>', '<text x="995" y="142" font-size="11">Translucent polygons can overlap.</text>']
    for i,(biome,color) in enumerate(COLORS.items()):
        y=169+i*28
        out.append(f'<rect x="995" y="{y-13}" width="19" height="17" fill="{color}" fill-opacity=".55" stroke="{color}"/><text x="1024" y="{y}" font-size="14">{esc(biome)}</text>')
    out += ['<path d="M995 427 H1015" stroke="#555b64" stroke-dasharray="6 4"/><text x="1024" y="431" font-size="12">Variant / local edge</text>',
            '<path d="M995 451 H1015" stroke="#555b64" stroke-dasharray="2 5"/><text x="1024" y="455" font-size="12">Unclassified edge</text>',
            '<circle cx="1005" cy="475" r="4" fill="#243037"/><text x="1024" y="479" font-size="12">Unique replay result</text>',
            '<circle cx="1005" cy="499" r="4" fill="#d62728"/><text x="1024" y="503" font-size="12">Replay needs review</text>',
            '<path d="M1004 568 V537 l-7 10 m7 -10 l7 10" stroke="#243037" stroke-width="1.5" fill="none"/><text x="1004" y="531" text-anchor="middle" font-size="12">+Y</text>',
            f'<text x="995" y="605" font-size="13">{len(rs)} spatial records</text>',
            f'<text x="995" y="628" font-size="13">{len(replay)} replay samples</text>',
            '<text x="45" y="880" font-size="13">Geometry only • overlapping shapes are not precedence • no weather or climate selection is inferred.</text>', '</g></svg>']
    path.write_text('\n'.join(out),encoding='utf-8')


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('geometry',type=Path)
    parser.add_argument('--worldspace',type=number,default=60)
    parser.add_argument('--replay',type=Path,default=Path(__file__).with_name('NativeBiomeReplay-Alpha38.csv'))
    parser.add_argument('--output',type=Path,required=True,help='fresh output directory (must not already exist)')
    args=parser.parse_args()
    if not args.worldspace:
        parser.error('worldspace zero is quarantined')
    records=read_geometry(args.geometry)
    replay=read_replay(args.replay,records,args.worldspace)
    summary=dict(worldspace=f'0x{args.worldspace:08X}',records=len(records),quarantined=sum(not r['worldspace'] for r in records),
                 worldspaceRecords=sum(r['worldspace']==args.worldspace for r in records),
                 broadRecords=sum(r['worldspace']==args.worldspace and r['role'] in BROAD for r in records),
                 replayStatus=dict(Counter(r['status'] for r in replay)),replayExpectations=dict(Counter(r['expectation'] for r in replay)),
                 caveat='Sample counts only; no area, exact boundary, or climate-selection claim.')
    summary['recordBounds'] = []
    for r in records:
        if r['worldspace'] != args.worldspace:
            continue
        points = [v for poly in r['polygons'] for v in poly]
        bounds = ([min(v[0] for v in points), min(v[1] for v in points),
                   max(v[0] for v in points), max(v[1] for v in points)] if points else None)
        summary['recordBounds'].append(dict(formId=f"0x{r['id']:08X}", editorId=r['editorId'],
            biome=r['biome'], role=r['role'], incomplete=r['incomplete'],
            polygons=len(r['polygons']), vertices=len(points), boundsXY=bounds))
    args.output.mkdir(parents=True,exist_ok=False)
    write_map(args.output/'native-biome-map.svg',records,replay,args.worldspace)
    fields=['label','worldspace','x','y','observed','expectedBiome','status','biome','containingBiomes','broadIds','localIds','unclassifiedIds','expectation']
    with (args.output/'native-biome-replay.csv').open('w',newline='',encoding='utf-8') as f:
        writer=csv.DictWriter(f,fieldnames=fields);writer.writeheader();writer.writerows(replay)
    (args.output/'native-biome-summary.json').write_text(json.dumps(summary,indent=2)+'\n',encoding='utf-8')
    print(json.dumps({k:v for k,v in summary.items() if k!='recordBounds'},indent=2))

if __name__=='__main__':
    main()
