#!/usr/bin/env python3
"""Run the real portable C++ preview against an Alpha-38 geometry export.
Requires a locally built AetherclimeBiomeClimatePreviewTests executable.
Standardized July 15 15:00, clear, zero anomaly and elevation; NOT historical temps.
Does not modify game data or config. Output is stdout CSV.
"""
import argparse
import csv
import importlib.util
import json
import subprocess
from pathlib import Path


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('geometry',type=Path)
    p.add_argument('executable',type=Path)
    p.add_argument('--replay',type=Path,default=Path(__file__).with_name('NativeBiomeReplay-Alpha38.csv'))
    args=p.parse_args()
    spec=importlib.util.spec_from_file_location('atlas38',Path(__file__).with_name('Analyze-NativeBiomeAtlas.py'))
    mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
    records=mod.read_geometry(args.geometry)
    roles={'unclassified':0,'broad':1,'no-precip-variant':2,'local-override':3}
    lines=[str(len(records))]
    for r in records:
        lines.append(f"{r['id']} {r['worldspace']} {int(r['incomplete'])} {roles[r['role']]} {json.dumps(r['biome'])} {len(r['polygons'])}")
        for poly in r['polygons']:
            lines.append(str(len(poly)))
            lines.extend(f'{x:.17g} {y:.17g}' for x,y in poly)
    with args.replay.open(encoding='utf-8-sig',newline='') as f:
        samples=list(csv.DictReader(f))
    lines.append(str(len(samples)))
    for r in samples:
        # Historical provenance determines the legacy comparison profile, not the climate selection.
        observed=r['observed'].lower()
        if observed.startswith('fallback'): region='temperate'
        elif 'falkreath' in observed: region='falkreath'
        elif 'eastmarch' in observed: region='eastmarch'
        elif 'winterhold' in r['label'].lower(): region='winterhold'
        else: raise ValueError('Cannot establish legacy profile for '+r['label'])
        lines.append(f"{json.dumps(r['label'])} {mod.number(r['worldspace'])} {mod.coordinate(r['x']):.17g} {mod.coordinate(r['y']):.17g} {region}")
    subprocess.run([str(args.executable.resolve()),'--replay'],input='\n'.join(lines)+'\n',text=True,check=True)

if __name__=='__main__': main()
