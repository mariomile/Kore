# usage: frames.py video.mp4  -> prints change-onset and settle times (ms) using tiny gray frames
import subprocess, sys, json
v=sys.argv[1]; W,H=36,78
pts=[float(x.split('=')[1]) for x in subprocess.run(['ffprobe','-v','error','-select_streams','v','-show_entries','frame=pts_time','-of','default=nw=1',v],capture_output=True,text=True).stdout.split() if '=' in x and x.split('=')[1] not in ('N/A','')]
raw=subprocess.run(['ffmpeg','-v','error','-i',v,'-vf',f'scale={W}:{H}','-fps_mode','passthrough','-f','rawvideo','-pix_fmt','gray','-'],capture_output=True).stdout
n=len(raw)//(W*H); fr=[raw[i*W*H:(i+1)*W*H] for i in range(n)]; pts=pts[:n]
def d(a,b): return sum(abs(x-y) for x,y in zip(a,b))/len(a)
first=fr[0]; last=fr[-1]
onset=next((i for i in range(n) if d(fr[i],first)>2), None)
settle=next((i for i in range(n) if d(fr[i],last)<1.5 and all(d(fr[j],last)<1.5 for j in range(i,n))), None)
print(json.dumps({'frames':n,'onset_s':pts[onset] if onset is not None else None,'settle_s':pts[settle] if settle is not None else None,'onset_to_settle_ms':round((pts[settle]-pts[onset])*1000) if onset is not None and settle is not None else None}))
