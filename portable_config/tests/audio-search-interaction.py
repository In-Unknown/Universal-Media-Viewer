"""Focused synthetic audio search hover, focus and text cursor check."""
import time, ctypes as c, sys
from ctypes import wintypes as wt
from pathlib import Path
from PIL import ImageGrab
import numpy as np
from player_session import Player,ROOT
from window_capture import window,capture_client,u
out=ROOT/'portable_config/cache/runtime/audio-search-interaction'
source=ROOT/'portable_config/cache/runtime/flatten-playlist/source.wav'
exe=Path(sys.argv[1]) if len(sys.argv)>1 else None
config=['--config-dir='+str(exe.parent/'portable_config')] if exe and (exe.parent/'portable_config/scripts/viewer-audio.lua').is_file() else []
u.FindWindowExW.argtypes=[wt.HWND,wt.HWND,wt.LPCWSTR,wt.LPCWSTR]
u.FindWindowExW.restype=wt.HWND
u.SendMessageW.argtypes=[wt.HWND,wt.UINT,wt.WPARAM,wt.LPARAM];u.SendMessageW.restype=c.c_ssize_t
u.GetForegroundWindow.restype=wt.HWND
u.GetFocus.restype=wt.HWND
imm=c.WinDLL('imm32')
imm.ImmGetDefaultIMEWnd.argtypes=[wt.HWND];imm.ImmGetDefaultIMEWnd.restype=wt.HWND
u.GetKeyboardLayout.argtypes=[wt.DWORD];u.GetKeyboardLayout.restype=wt.HANDLE
u.GetKeyboardLayoutList.argtypes=[c.c_int,c.POINTER(wt.HANDLE)]
with Player(out,geometry='1100x800+20+20',executable=exe,extra_args=config+[str(source)]) as p:
 p.wait(lambda:p.prop('user-data/viewer/mode')=='audio')
 p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('path')==str(source))
 p.cmd('script-message-to','viewer_audio','toggle-playlist')
 state=p.wait(lambda:(p.prop('user-data/viewer/audio-layout') or {}).get('drawer')=='playlist'
              and (p.prop('user-data/viewer/audio-layout') or {}).get('progress',0)>.99
              and p.prop('user-data/viewer/audio-layout'))
 search=next(b for b in state['buttons'] if b['name']=='search')
 x,y=int(search['x']+search['w']/2),int(search['y']+search['h']/2)
 hwnd=window(p.proc.pid)
 # Activate only the fixture, then guard every system keystroke by foreground HWND.
 assert u.SetWindowPos(hwnd,-1,20,20,0,0,0x0041)
 foreground=u.GetForegroundWindow(); thread=u.GetWindowThreadProcessId(foreground,None)
 me=c.windll.kernel32.GetCurrentThreadId()
 attached=me!=thread and u.AttachThreadInput(me,thread,True)
 try: u.SetForegroundWindow(hwnd)
 finally:
  if attached:u.AttachThreadInput(me,thread,False)
 p.wait(lambda:u.GetForegroundWindow()==hwnd)
 p.cmd('mouse',int(search['x']-4),y);time.sleep(.22)
 before=np.asarray(capture_client(hwnd))
 p.cmd('mouse',x,y)
 p.wait(lambda:p.prop('user-data/viewer/cursor')=='text')
 time.sleep(.22)
 hover=np.asarray(capture_client(hwnd))
 region=(slice(int(search['y'])+3,int(search['y']+search['h'])-3),
         slice(int(search['x'])+5,int(search['x']+search['w'])-5))
 difference=np.abs(hover[region].astype('int16')-before[region].astype('int16')).mean()
 assert difference>1,('No visible hover change',difference)
 p.cmd('keypress','MBTN_LEFT')
 time.sleep(.22)
 focused=np.asarray(capture_client(hwnd))
 border=(slice(int(search['y']),int(search['y'])+3),slice(int(search['x'])+8,int(search['x']+search['w'])-8))
 focus_difference=np.abs(focused[border].astype('int16')-hover[border].astype('int16')).mean()
 assert focus_difference>1,('No visible focus change',focus_difference)
 p.cmd('mouse',int(search['x']-4),y)
 p.wait(lambda:p.prop('user-data/viewer/cursor')=='arrow')
 edit=p.wait(lambda:u.FindWindowExW(hwnd,None,'Edit',None))
 assert u.IsWindowVisible(edit) and p.prop('user-data/viewer/audio-layout')['search_focused']
 ime=imm.ImmGetDefaultIMEWnd(edit);assert ime,'Editor has no IME window'
 def content():
  buf=c.create_unicode_buffer(128);u.SendMessageW(edit,0x000D,len(buf),c.addressof(buf));return buf.value
 def key(vk,modifier=None):
  assert u.GetForegroundWindow()==hwnd
  def send(k,up=False):
   flags=(2 if up else 0) | (1 if k in (0x25,0x27,0x23,0x24) else 0)
   u.keybd_event(k,u.MapVirtualKeyW(k,0),flags,0)
  if modifier:send(modifier)
  try:
   send(vk);send(vk,True)
  finally:
   if modifier:send(modifier,True)
  time.sleep(.05)
 if '--pinyin' in sys.argv:
  layouts=(wt.HANDLE*u.GetKeyboardLayoutList(0,None))();u.GetKeyboardLayoutList(len(layouts),layouts)
  chinese=next((h for h in layouts if h & 0xffff==0x0804),None)
  assert chinese,'No active Simplified Chinese input profile on this test desktop'
  thread=u.GetWindowThreadProcessId(edit,None);orig=u.GetKeyboardLayout(thread)
  mode=-1
  try:
   u.PostMessageW(edit,0x50,0,chinese)
   p.wait(lambda:u.GetKeyboardLayout(thread)==chinese)
   ime=imm.ImmGetDefaultIMEWnd(edit)
   if not u.SendMessageW(ime,0x283,5,0): u.SendMessageW(ime,0x283,6,1)
   mode=u.SendMessageW(ime,0x283,1,0)
   if mode>=0 and not mode&1: u.SendMessageW(ime,0x283,2,mode|1)
   for letter in 'NIHAO':key(ord(letter))
   time.sleep(.25);key(0x20)
   p.wait(lambda:any('\u3400'<=ch<='\u9fff' for ch in content()),timeout=2)
   print('PASS chosen Chinese IME commits Han characters from n-i-h-a-o + Space',flush=True)
   key(ord('A'),0x11);key(0x08)
  finally:
   if mode>=0: u.SendMessageW(ime,0x283,2,mode)
   u.PostMessageW(edit,0x50,0,orig)
 for char in '你好ab':u.SendMessageW(edit,0x0286,ord(char),0)  # WM_IME_CHAR, Unicode window
 p.wait(lambda:content()=='你好ab')
 key(0x23);assert u.SendMessageW(edit,0xB0,0,0)==(4<<16|4)
 key(0x25,0x10);sel=u.SendMessageW(edit,0xB0,0,0);assert sel==(4<<16|3),(sel&0xffff,sel>>16,len(content()))
 key(0x25,0x10);assert u.SendMessageW(edit,0xB0,0,0)==(4<<16|2)
 key(0x27,0x10);assert u.SendMessageW(edit,0xB0,0,0)==(4<<16|3)
 key(0x08);p.wait(lambda:content()=='你好a')
 key(ord('A'),0x11);assert u.SendMessageW(edit,0xB0,0,0)==(3<<16)
 key(0x08);p.wait(lambda:content()=='')
 # Check the actual desktop interior; OS caret and glyphs must share a text run.
 for char in 'nihao':u.SendMessageW(edit,0x0102,ord(char),0)
 key(0x23)
 tid=u.GetWindowThreadProcessId(edit,None)
 class GUI(c.Structure):
  _fields_=[('size',wt.DWORD),('flags',wt.DWORD)]+[(k,wt.HWND) for k in ('active','focus','capture','menu','move','caret')]+[('rect',wt.RECT)]
 gui=GUI();gui.size=c.sizeof(gui);assert u.GetGUIThreadInfo(tid,c.byref(gui)) and gui.caret==edit
 rect=wt.RECT();u.GetWindowRect(edit,c.byref(rect));time.sleep(.08)
 pixels=np.asarray(ImageGrab.grab(bbox=(rect.left,rect.top,rect.right,rect.bottom),include_layered_windows=True))
 caret=gui.rect.left;ink=np.where((pixels[:,:caret,:3].max(axis=2)<150).any(axis=0))[0]
 assert len(ink)>4 and 0<=caret-1-int(ink[-1])<=3, ('caret gap',caret,list(ink[-2:]))
 print('PASS last glyph to caret gap',caret-1-int(ink[-1]),'physical pixels',flush=True)
 key(ord('A'),0x11);key(0x08)
 # A committed Han character filters out this synthetic, ASCII-named track.
 for char in '中文':u.SendMessageW(edit,0x0286,ord(char),0)
 p.wait(lambda:content()=='中文' and not any(b['name']=='row' for b in p.prop('user-data/viewer/audio-layout')['buttons']))
 print('PASS IME context, committed Chinese, filtered results, Ctrl+A and Shift+Left/Right',flush=True)
 time.sleep(.18)
 with_query=np.asarray(capture_client(hwnd))
 p.cmd('mouse',x,int(search['y']-18));p.cmd('keypress','MBTN_LEFT')
 p.wait(lambda:p.prop('user-data/viewer/audio-layout')['search_focused'] is False)
 time.sleep(.22)
 blurred=np.asarray(capture_client(hwnd))
 assert not u.IsWindowVisible(edit)
 p.cmd('keypress','z');time.sleep(.12)
 after_key=np.asarray(capture_client(hwnd))
 field=(slice(int(search['y'])+4,int(search['y']+search['h'])-4),
        slice(int(search['x'])+8,int(search['x']+search['w'])-8))
 assert np.abs(with_query[field].astype('int16')-hover[field].astype('int16')).mean()>.4
 remaining=float(np.abs(blurred[field].astype('int16')-after_key[field].astype('int16')).mean())
 assert remaining<.2, ('Search field changed after blur',remaining)
 print('PASS audio search hover/focus pixels and text/arrow cursor',round(float(difference),2),round(float(focus_difference),2))
