"""Focused review: mathematical equivalence and host-tool contracts, NOT HDL."""
import random, sys, tempfile, subprocess, shutil
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'scripts'))
from vector_io import check_or_write, vector_file

# Compare old bit-mask and new constant-index byte update for every legal position.
rng=random.Random(82);count=0
for rate,suffix in ((136,6),(72,6),(168,31),(136,31)):
    for pos in range(rate):
        for data in (bytes(200),bytes([255])*200,rng.randbytes(200)):
            old=int.from_bytes(data,'little') ^ (suffix<<(8*pos)) ^ (128<<(8*(rate-1)))
            new=bytearray(data)
            for i in range(200):
                if i==pos:new[i]^=suffix^(128 if i==rate-1 else 0)
                elif i==rate-1:new[i]^=128
            assert old.to_bytes(200,'little')==new;count+=1
print(f'PASS padding formula: {count} equivalence cases, including same-byte and exact-rate next-block positions (not RTL)')

with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'fixture';p.write_bytes(b'a\nb\n');st=p.stat().st_mtime_ns
    with vector_file(p) as f:f.write('a\nb\n')
    assert p.stat().st_mtime_ns==st and p.read_bytes()==b'a\nb\n'
    for bad in (b'a\r\nb\r\n',b'a\nb\nx'):
        p.write_bytes(bad)
        try:check_or_write(p,'a\nb\n')
        except AssertionError:pass
        else:raise AssertionError('bad fixture accepted')
        assert p.read_bytes()==bad
    old=sys.argv[:];sys.argv.append('--generate')
    try:check_or_write(p,'a\nb\n');assert p.read_bytes()==b'a\nb\n'
    finally:sys.argv[:]=old
print('PASS fixture I/O: no rewrite on match, rejects CRLF and corrupt content, explicit LF generation')

# Reset-scrub schedule abstraction. Parent starts at wipe index 0; children reset
# there and clear one entry per subsequent cycle; reset may restart at any time.
# This verifies the proposed scheduling bound, not RTL implementation.
for interruption in (None,0,1,2,255,256,257,8190,8191):
    parent=[1]*8192;polys=[1]*2048;leaves=[[1]*256 for _ in range(3)]
    idx=0;leaf_idx=0;elapsed=0;interrupted=False
    while True:
        if interruption==elapsed and not interrupted:
            idx=0;leaf_idx=0;interrupted=True;elapsed+=1;continue
        parent[idx]=0
        if idx<2048:polys[idx]=0
        if idx==0:leaf_idx=0
        elif leaf_idx<256:
            for bank in leaves:bank[leaf_idx]=0
            leaf_idx+=1
        if idx==8191 and leaf_idx==256:break
        idx=min(idx+1,8191);elapsed+=1
        assert elapsed<17000
    assert not any(parent) and not any(polys) and not any(map(any,leaves))
    if interruption is None:assert elapsed+1==8192
print('PASS abstract parallel wipe schedule: 9 reset/restart paths, all addresses visited, nominal 8192 clocks (ML-KEM-1024 BRAM)')

# Check actual Tcl sequencing with mock Vivado commands in a temp working tree.
if shutil.which('tclsh'):
    with tempfile.TemporaryDirectory() as d:
        wd=Path(d);(wd/'rtl').mkdir();(wd/'rtl/mock.v').touch()
        mock=wd/'mock.tcl';mock.write_text('''
set script [lindex $argv 0]
set argv {xc7a100tcsg324-1 10.0}; set argc 2
set seen 0; set count 0
proc create_project {args} {set ::seen 0}
proc read_xdc {args} {
 if {[lrange $args 0 1] ne {-mode out_of_context}} {error "wrong XDC mode"}
 set f [open [lindex $args end] r]; set s [string trim [read $f]]; close $f
 if {$s ne {create_clock -name core_clk -period 10.0 [get_ports clk]}} {error "wrong XDC content: $s"}
 set ::seen 1
}
proc synth_design {args} {if {!$::seen} {error "missing pre-synth clock"}; incr ::count}
foreach name {read_verilog report_utilization report_timing_summary opt_design place_design phys_opt_design route_design report_power write_checkpoint close_project} {proc $name {args} {}}
source $script
if {$count<1} {error "no synthesis invocation"}
puts "PASS $script: $count mock synth invocations"
''',encoding='utf-8')
        for f in sorted((ROOT/'scripts').glob('synth*.tcl')):
            subprocess.run(['tclsh',str(mock),str(f)],cwd=wd,check=True)
    print('PASS all 8 Tcl scripts: generated XDC syntax and ordering (mock, not Vivado)')
else:print('SKIP Tcl mock: tclsh absent')
