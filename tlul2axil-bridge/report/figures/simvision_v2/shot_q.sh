#!/bin/bash
# usage: bash shot_q.sh v1|v2   -> runs tb_wave_q on that design and saves shot_<v>.xwd
V=$1
cd ~/vlsi1/FP/v2
export CDS_LIC_FILE=/usr/local/packages/cadence_2022/license.dat LM_LICENSE_FILE=/usr/local/packages/cadence_2022/license.dat
export PATH=/usr/local/packages/cadence_2022/XCELIUM2209/tools.lnx86/bin:$PATH
if [ "$V" = v1 ]; then D="-define BASELINE"; R=tlul2axil.v; else D=""; R=tlul2axil_q.v; fi
rm -rf waves.shm xcelium_w
xrun -64bit +access+r -xmlibdirname xcelium_w $D -input probe.tcl tb_wave_q.v $R axil_slave_model.v > wave_$V.log 2>&1 || { tail wave_$V.log; exit 1; }
rm -rf waves_$V.shm; mv waves.shm waves_$V.shm
sed "s#./waves.shm#./waves_$V.shm#" sv_wave_q.tcl > sv_$V.tcl
D2=:$((70 + RANDOM % 20))
Xvfb $D2 -screen 0 1920x1080x24 -nolisten tcp >/dev/null 2>&1 & XP=$!
sleep 2
DISPLAY=$D2 simvision -64bit -nosplash -input sv_$V.tcl > sv_$V.log 2>&1 & SVP=$!
sleep ${WAIT:-20}
DISPLAY=$D2 xwd -root -silent -out shot_$V.xwd
kill $SVP $XP 2>/dev/null; sleep 1
ls -la shot_$V.xwd
