import subprocess,sys,json
v=sys.argv[1]; W,H=72,156
pts=[float(x.split('=')[1]) for x in subprocess.run(['ffprobe','-v','error','-select_streams','v','-show_entries','frame=pts_time','-of','default=nw=1',v],capture_output=True,text=True).stdout.split() if '=' in x and x.split('=')[1] not in ('N/A','')]
raw=subprocess.run(['ffmpeg','-v','error','-i',v,'-vf',f'scale={W}:{H}','-fps_mode','passthrough','-f','rawvideo','-pix_fmt','gray','-'],capture_output=True).stdout
n=len(raw)//(W*H); fr=[raw[i*W*H:(i+1)*W*H] for i in range(n)]
d=lambda a,b: sum(abs(x-y) for x,y in zip(a,b))/len(a)
ch=[(round(pts[i],3),round(d(fr[i],fr[i-1]),2)) for i in range(1,n) if d(fr[i],fr[i-1])>0.05]
print(n,ch)
