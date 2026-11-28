#!/usr/bin/env python3
"""Render four pure-season baseline maps via the actual portable C++ model.
Python 3.9+, numpy and matplotlib. Never writes to the game or input configuration.
For documentation, gaps outside the native footprints are left unpainted.
"""
import argparse
import csv
import importlib.util
import io
import json
import math
import subprocess
from pathlib import Path
from collections import Counter
import numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.colors import LinearSegmentedColormap, Normalize
from matplotlib.ticker import FuncFormatter
from matplotlib.patches import Patch

SEASONS = ['Winter', 'Spring', 'Summer', 'Autumn']


def geometry_module():
    spec = importlib.util.spec_from_file_location('atlas38', Path(__file__).with_name('Analyze-NativeBiomeAtlas.py'))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def merge(base, override):
    """Merge user settings over template at the object level, preserving arrays."""
    for k, v in override.items():
        if isinstance(v, dict) and isinstance(base.get(k), dict):
            merge(base[k], v)
        else:
            base[k] = v
    return base


def native_lines(records):
    roles = {'unclassified': 0, 'broad': 1, 'no-precip-variant': 2, 'local-override': 3}
    lines = [str(len(records))]
    for r in records:
        lines.append(f"{r['id']} {r['worldspace']} {int(r['incomplete'])} {roles[r['role']]} {json.dumps(r['biome'])} {len(r['polygons'])}")
        for poly in r['polygons']:
            lines.append(str(len(poly)))
            lines.extend(f'{x:.17g} {y:.17g}' for x, y in poly)
    return lines


def config_lines(c):
    def floats(seq, count):
        if len(seq) != count or any(isinstance(x, bool) or not isinstance(x, (int,float)) or not math.isfinite(x) for x in seq):
            raise ValueError('invalid numeric config')
        return ' '.join(f'{x:.17g}' for x in seq)
    profiles, gradients = c['profiles'], c['gradients']
    if set(gradients)-set(profiles):
        raise ValueError('gradient without a biome profile')
    # Map shows actual covered geometry only: no extrapolated fills.
    lines = [f"{int(c['spatialGradientEnabled'])} " + floats([c['gradientSouthYRaw'], c['gradientNorthYRaw'], 0, c['gapSeparationRawUnits']], 4) + f" {len(profiles)}"]
    for key, profile in sorted(profiles.items()):
        if not key or any(z in key for z in ',"\\\n\r'):
            raise ValueError('invalid profile key for offline stream')
        g = gradients.get(key)
        line = json.dumps(key) + ' ' + floats(profile['seasonalMeanC'], 4) + ' ' + floats([profile['diurnalAmplitudeC']], 1) + f' {int(g is not None)}'
        if g is not None:
            line += ' ' + floats(g['southOffsetC'],4) + ' ' + floats(g['northOffsetC'],4)
        lines.append(line)
    return lines


def run_grid(records, c, executable, bounds, nx, ny, world):
    lines = native_lines(records) + config_lines(c) + [f'{world} {nx} {ny} ' + ' '.join(f'{v:.17g}' for v in bounds)]
    result = subprocess.run([str(executable.resolve()), '--seasonal-grid'], input='\n'.join(lines)+'\n', text=True, capture_output=True, check=True)
    return result.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('geometry', type=Path)
    parser.add_argument('executable', type=Path, help='built AetherclimeBiomeClimatePreviewTests executable')
    parser.add_argument('--config', type=Path, help='optional existing config JSON; missing keys use template defaults')
    parser.add_argument('--output-dir', type=Path, required=True)
    parser.add_argument('--width', type=int, default=420, help='grid samples along X (100–500)')
    parser.add_argument('--no-gradient', action='store_true', help='disable the gradient in this report')
    args = parser.parse_args()
    if not 100 <= args.width <= 500:
        parser.error('width must be 100–500')
    mod = geometry_module()
    records = mod.read_geometry(args.geometry)
    c = json.loads((Path(__file__).parents[1]/'Data/SKSE/Plugins/Aetherclime/config.json').read_text())['biomeClimate']
    if args.config:
        c = merge(c, json.loads(args.config.read_text(encoding='utf-8-sig'))['biomeClimate'])
    c['spatialGradientEnabled'] = not args.no_gradient
    world = 60
    polygons = [(r['biome'], p) for r in records if r['worldspace']==world and r['role'] in mod.BROAD for p in r['polygons']]
    pts = [v for _, p in polygons for v in p]
    if not pts:
        raise ValueError('no Tamriel broad-biome geometry')
    xmin, xmax = min(p[0] for p in pts), max(p[0] for p in pts)
    ymin, ymax = min(p[1] for p in pts), max(p[1] for p in pts)
    pad = 7000
    bounds = xmin-pad, xmax+pad, ymin-pad, ymax+pad
    nx=args.width; ny=max(1,round(nx*(bounds[3]-bounds[2])/(bounds[1]-bounds[0])))
    source = run_grid(records, c, args.executable, bounds, nx, ny, world)
    args.output_dir.mkdir(exist_ok=True, parents=True)
    (args.output_dir/'seasonal-baseline-grid.csv').write_text(source, encoding='utf-8')
    arrays = np.full((4,ny,nx), np.nan)
    unresolved = np.zeros((ny,nx), bool)
    counts=Counter(); seen=set()
    for row in csv.DictReader(io.StringIO(source)):
        x,y=int(row['ix']),int(row['iy'])
        if not (0<=x<nx and 0<=y<ny) or (x,y) in seen:
            raise ValueError('unexpected grid cell')
        seen.add((x,y));counts[row['status']]+=1
        for i,season in enumerate(SEASONS):
            if row[season.lower()+'C']:
                arrays[i,y,x]=float(row[season.lower()+'C'])
        unresolved[y,x]=not np.isfinite(arrays[0,y,x]) and row['status'] not in ('no-biome-coverage','gap-too-far','gap-ambiguous')
    if len(seen)!=nx*ny or not np.isfinite(arrays).any():
        raise ValueError('incomplete or empty model output')
    lo=min(-20,math.floor(float(np.nanmin(arrays))/5)*5);hi=max(25,math.ceil(float(np.nanmax(arrays))/5)*5)
    norm=Normalize(lo,hi)
    # Shared diverging thermal scale, explicitly anchored to freezing.
    stops=[(lo,'#24385b'),(-15,'#3d64a0'),(-5,'#76a8d2'),(0,'#d1edf3'),(5,'#e8edc0'),(15,'#e7b65e'),(hi,'#ad4f32')]
    cmap=LinearSegmentedColormap.from_list('aetherclime-thermal',[(norm(t),v) for t,v in stops],N=256)
    cmap.set_bad((0,0,0,0))
    from matplotlib.cm import ScalarMappable
    bg='#f7f5ef'; ink='#263744'; water='#e5e9e8'; muted='#52646b'
    def map_axis(ax,i):
        ax.set_facecolor(water)
        ax.imshow(np.ma.masked_invalid(arrays[i]),origin='lower',extent=bounds,cmap=cmap,norm=norm,interpolation='nearest',aspect='equal',zorder=2)
        # Unresolved covered queries are distinct from the empty exterior.
        if unresolved.any():
            a=np.ma.masked_where(~unresolved,np.ones_like(unresolved,dtype=float))
            ax.imshow(a,origin='lower',extent=bounds,cmap=LinearSegmentedColormap.from_list('unknown',['#a4abad','#a4abad']),vmin=0,vmax=1,interpolation='nearest',aspect='equal',zorder=3)
        for _, poly in polygons:
            x,y=zip(*(poly+[poly[0]]));ax.plot(x,y,color='#293a42',alpha=.25,lw=.42,zorder=4)
        ax.set_xlim(bounds[:2]);ax.set_ylim(bounds[2:]);ax.set_aspect('equal')
        ax.xaxis.set_major_formatter(FuncFormatter(lambda a,b:f'{a/1000:.0f}k'))
        ax.yaxis.set_major_formatter(FuncFormatter(lambda a,b:f'{a/1000:.0f}k'))
        ax.tick_params(colors=muted,labelsize=7,length=3)
        for spine in ax.spines.values():spine.set_color('#c5cfcd');spine.set_linewidth(.7)
        ax.annotate('', xy=(.965,.923), xytext=(.965,.835), xycoords='axes fraction',arrowprops=dict(arrowstyle='-|>',lw=1.1,color=ink));ax.text(.965,.945,'N',transform=ax.transAxes,ha='center',va='center',fontsize=8,color=ink)
    def colorbar(fig,cax):
        cb=fig.colorbar(ScalarMappable(norm=norm,cmap=cmap),cax=cax,orientation='horizontal',ticks=list(range(int(lo),int(hi)+1,5)))
        cb.ax.tick_params(labelsize=8,length=3,colors=ink);cb.outline.set_visible(False)
        cb.set_label('Modeled seasonal mean air temperature (°C)',color=ink,fontsize=9,labelpad=5)
    note=('Coastal north–south gradient ON' if c['spatialGradientEnabled'] else 'Spatial gradient OFF')+'  •  Pure-season baseline; no daily, weather, anomaly or elevation offsets'
    def footer(fig):
        fig.text(.07,.052,'Native biome footprints • not terrain, hold borders or playable land extent',color=muted,fontsize=8)
        fig.text(.07,.03,'Pale background: no native polygon coverage  |  Gray: unresolved covered geometry',color=muted,fontsize=8)
        fig.text(.93,.03,'AETHERCLIME / α40',ha='right',color=muted,fontsize=8,weight='bold')
    for i,season in enumerate(SEASONS):
        fig=plt.figure(figsize=(9,7.8),facecolor=bg)
        fig.text(.07,.955,'A E T H E R C L I M E   /   N A T I V E   C L I M A T E   A T L A S',size=9,color=muted,weight='bold')
        fig.text(.07,.902,season,fontsize=34,color=ink,weight='bold')
        fig.text(.07,.87,note,fontsize=8.1,color=muted)
        ax=fig.add_axes([.105,.19,.82,.64]);map_axis(ax,i)
        colorbar(fig,fig.add_axes([.16,.118,.68,.023]));footer(fig)
        fig.savefig(args.output_dir/f'climate-{season.lower()}.png',dpi=160,facecolor=bg);plt.close(fig)
    fig=plt.figure(figsize=(13,11),facecolor=bg)
    fig.text(.06,.962,'A E T H E R C L I M E   /   A L P H A  4 0',size=11,color=muted,weight='bold')
    fig.text(.06,.923,'Skyrim across four seasons',fontsize=30,color=ink,weight='bold')
    fig.text(.06,.897,note,fontsize=10,color=muted)
    for i,season in enumerate(SEASONS):
        x=.07+(i%2)*.47;y=.535-(i//2)*.365
        ax=fig.add_axes([x,y,.405,.305]);map_axis(ax,i);ax.set_title(season,loc='left',fontsize=17,color=ink,weight='bold',pad=7)
    colorbar(fig,fig.add_axes([.22,.103,.56,.016]));footer(fig)
    fig.savefig(args.output_dir/'seasonal-climate-atlas.png',dpi=160,facecolor=bg);plt.close(fig)
    summary={'worldspace':world,'grid':[nx,ny],'boundsRaw':bounds,'sampledGridPositions':len(seen),'resolvedGridPositions':int(np.isfinite(arrays[0]).sum()),'statusCounts':dict(counts),'gradientEnabled':c['spatialGradientEnabled'],'gradientYRaw':[c['gradientSouthYRaw'],c['gradientNorthYRaw']],'seasonalRangeC':{season:[float(np.nanmin(arrays[i])),float(np.nanmax(arrays[i]))] for i,season in enumerate(SEASONS)},'note':'Pure-season baseline only; nearby extrapolation disabled; grid counts not playable area.'}
    (args.output_dir/'seasonal-atlas-summary.json').write_text(json.dumps(summary,indent=2)+'\n')
    print(json.dumps(summary,indent=2))

if __name__=='__main__':main()
