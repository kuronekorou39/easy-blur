import subprocess, sys
# 0〜1 の符号値（その動画の色の決まりのまま）。灰色5段、白、原色、肌色など
P=[(0,0,0),(.25,.25,.25),(.5,.5,.5),(.75,.75,.75),(.9,.9,.9),(1,1,1),(.75,.1,.1),(.1,.75,.1),(.1,.1,.75),(.62,.5,.42),(.75,.75,.1),(.4,.3,.25)]
for n,prim,trc,mat in (('hlg','bt2020','arib-std-b67','bt2020nc'),('pq','bt2020','smpte2084','bt2020nc'),('sdr','bt709','bt709','bt709')):
    raw=b''.join(int(round(v*65535)).to_bytes(2,'little') for _ in range(360) for p in P for _ in range(80) for v in p)
    subprocess.run(['ffmpeg','-y','-v','error','-f','rawvideo','-pix_fmt','rgb48le','-s','960x360','-r','30','-i','-','-vf',
      f'loop=29:1:0,scale=out_color_matrix={"bt2020" if n!="sdr" else "bt709"}:out_range=tv,format=yuv420p10le,setparams=color_primaries={prim}:color_trc={trc}:colorspace={mat}:range=tv',
      '-c:v','libx265','-tag:v','hvc1','-x265-params',f'log-level=error:colorprim={prim}:transfer={trc}:colormatrix={mat}',f'{sys.argv[1]}/probe_{n}.mp4'],input=raw,check=True)
print('元の値', ' | '.join(','.join(str(round(v*255)) for v in p) for p in P))
