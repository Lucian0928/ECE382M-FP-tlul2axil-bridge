database require waves -search ./waves.shm
mmap new -reuse -name fsm -radix %d -contents {{%d=0 -label IDLE} {%d=1 -label RD} {%d=2 -label WR} {%d=3 -label RESP}}
window new WaveWindow -name Wave -geometry 1150x640+0+0
waveform using Wave
waveform add -signals {tb_wave.clk tb_wave.a_valid tb_wave.a_ready tb_wave.a_opcode tb_wave.awvalid tb_wave.awready tb_wave.wvalid tb_wave.wready tb_wave.bvalid tb_wave.bready tb_wave.arvalid tb_wave.arready tb_wave.rvalid tb_wave.rready tb_wave.d_valid tb_wave.d_ready tb_wave.d_opcode tb_wave.d_data}
set id [waveform add -signals {tb_wave.dut.state}]
waveform format $id -trace digital -radix fsm
waveform xview limits 25ns 225ns
