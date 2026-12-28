import os,pty,subprocess,select
m,s=pty.openpty()
proc=subprocess.Popen(['./exercise',os.ttyname(s)])
epc=bytes.fromhex('300833B2DDD9014000000001');tid=bytes.fromhex('E28038212000000000000002');user=bytearray(86);pc=b'\x34\0';mask=None;mode=1;writes=[];missed=False
while proc.poll() is None:
 if not select.select([m],[],[],.2)[0]:continue
 h=os.read(m,5);f=os.read(m,int.from_bytes(h[3:],'big')+2);assert (sum(h[1:])+sum(f[:-2]))%256==f[-2];c=h[2];d=f[:-2];p=b'\0';t=1
 if c==3:
  assert d==b'\0';p=b'\0JRD-4035 V2'
 elif c==18:mode=d[0]
 elif c==12:mask=d;assert d==bytes([2,0,0,0,0,96,0])+tid
 elif c==34:t=2;p=b'\xc8'+pc+epc+b'\0\0'
 elif c in (57,73):
  k=d[4];i=int.from_bytes(d[5:7],'big')*2;n=int.from_bytes(d[7:9],'big')*2;bank={1:b'\0\0'+pc+epc,2:tid,3:user}[k];p=b'\x0e'+pc+epc
  if c==57:
   if i+n>len(bank):c=255;p=b'\xa3'+p
   else:p+=bank[i:i+n]
  else:
   assert mask and mode==2 and len(d)==9+n;writes.append(k)
   if k==1:
    assert i==14 and n==2
    if not missed:
     missed=True;c=255;p=b'\x10';b=bytes([1,c,0,1])+p;os.write(m,b'\xbb'+b+bytes([sum(b)%256,126]));continue
    epc=epc[:i-4]+d[9:]+epc[i-4+n:]
   elif k==3:user[i:i+n]=d[9:]
   else:raise Exception(k)
   if k==3:c=255;p=b'\x10'
   else:p+=b'\0'
 else:raise Exception(c)
 b=bytes([t,c,0,len(p)])+p;os.write(m,b'\xbb'+b+bytes([sum(b)%256,126]))
assert proc.returncode==0 and writes==[3,1,1]