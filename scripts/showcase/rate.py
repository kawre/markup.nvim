import pickle, sys
d=pickle.load(open('out/clip_docker.pkl','rb'))
def stats_text(grid):
    # the stat tiles (rows 1-3) and the cpu/mem columns of the container rows
    rows=[''.join(c for c,_ in r) for r in grid]
    return rows[1] + '|' + '|'.join(r[60:100] for r in rows[5:11])
last=None; changes=[]
for t,_,grid,_ in d['frames']:
    if t < 1.5 or t > 3.2: continue   # a steady stretch, before any key is pressed
    s=stats_text(grid)
    if s!=last: changes.append(t); last=s
span=3.2-1.5
print(f"{len(changes)} changes of the stats in {span:.1f}s = {len(changes)/span:.1f}/s")
