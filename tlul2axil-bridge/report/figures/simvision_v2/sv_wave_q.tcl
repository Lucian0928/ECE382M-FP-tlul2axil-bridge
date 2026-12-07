database require waves -search ./waves.shm
window new WaveWindow -name Wave -geometry 1150x500+0+0
waveform using Wave
waveform add -signals {tb_wave_q.clk tb_wave_q.a_valid tb_wave_q.a_ready tb_wave_q.a_source tb_wave_q.arvalid tb_wave_q.rvalid tb_wave_q.awvalid tb_wave_q.wvalid tb_wave_q.bvalid tb_wave_q.d_valid tb_wave_q.d_source tb_wave_q.d_data}
waveform xview limits 25ns 405ns
