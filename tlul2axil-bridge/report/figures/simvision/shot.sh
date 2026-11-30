#!/bin/bash
cd ~/vlsi1/FP
export CDS_LIC_FILE=/usr/local/packages/cadence_2022/license.dat LM_LICENSE_FILE=/usr/local/packages/cadence_2022/license.dat
export PATH=/usr/local/packages/cadence_2022/XCELIUM2209/tools.lnx86/bin:$PATH
rm -rf waves.shm xcelium.d
xrun -64bit +access+r -input probe.tcl tb_wave.v tlul2axil.v axil_slave_model.v > xrun.log 2>&1 || { tail xrun.log; exit 1; }
D=:$((70 + RANDOM % 20))
Xvfb $D -screen 0 1920x1080x24 -nolisten tcp >/dev/null 2>&1 & XP=$!
sleep 2
DISPLAY=$D simvision -64bit -nosplash -input sv.tcl > sv.log 2>&1 & SV=$!
sleep ${WAIT:-25}
DISPLAY=$D xwd -root -silent -out shot.xwd
kill $SV $XP 2>/dev/null; sleep 1; pkill -u $USER -f "simvision.*sv.tcl" 2>/dev/null
ls -la shot.xwd; tail -5 sv.log
