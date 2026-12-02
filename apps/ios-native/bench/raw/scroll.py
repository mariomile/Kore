import subprocess,sys,json
v=sys.argv[1]; W,H=36,78
pts=[float(x.split('=')[1]) for x in subprocess.run(['ffprobe','-v','error','-select_streams','v','-show_entries','frame=pts_time','-of','default=nw=1',v],capture_output=True,text=True).stdout.split() if '=' in x]
raw=subprocess.run(['ffmpeg','-v','error','-i',v,'-vf',f'scale={W}:{H}','-fps_mode','passthrough','-f','rawvideo','-pix_fmt','gray','-'],capture_output=True).stdout
n=len(raw)//(W*H); fr=[raw[i*W*H:(i+1)*W*H] for i in range(n)]; pts=pts[:n]
d=lambda a,b: sum(abs(x-y) for x,y in zip(a,b))/len(a)
ch=[i for i in range(1,n) if d(fr[i],fr[i-1])>0.3]
a,b=ch[0],ch[-1]
gaps=[(pts[i]-pts[i-1])*1000 for i in range(a+1,b+1)]
dur=(pts[b]-pts[a])*1000
excess=sum(max(0,g-16.7) for g in gaps)
print(json.dumps({'active_ms':round(dur),'frames':len(gaps),'avg_fps':round(len(gaps)/(dur/1000),1),'gaps_over_25ms':sum(g>25 for g in gaps),'gaps_over_50ms':sum(g>50 for g in gaps),'longest_gap_ms':round(max(gaps)),'hitch_time_ratio_ms_per_s':round(excess/(dur/1000),1)}))
