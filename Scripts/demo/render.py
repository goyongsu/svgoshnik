from PIL import Image,ImageDraw,ImageFont
import json,subprocess,pathlib
root=pathlib.Path('docs/assets')
pathlib.Path('demo-render').mkdir(exist_ok=True)
data=json.loads((root/'demo-data.js').read_text().split(' = ',1)[1].strip().rstrip(';'))
for x in data:
 for s in ['', '-optimized']:
  subprocess.run(['ffmpeg','-hide_banner','-loglevel','error','-y','-i',str(root/(x['id']+s+'.svg')),'-vf','scale=160:160','-frames:v','1',str(pathlib.Path('demo-render')/(x['id']+s+'.png'))],check=True)
fonts='/usr/share/fonts/truetype/artifacts/inter/'
def font(s,b=False):return ImageFont.truetype(fonts+('Inter_700Bold.ttf' if b else 'Inter_400Regular.ttf'),s)
serif='/usr/share/fonts/truetype/artifacts/lora/Lora_400Regular.ttf'
icon=Image.open(root/'icon.png').convert('RGBA');icon.thumbnail((42,42))
titles=['Импорт SVG','Три файла в очереди','Оптимизация SVG','Добавление в коллекцию','Своя библиотека','Тёмная тема и предпросмотр']
caps=['Перетащите SVG в рабочее пространство.','Список и сетка — для работы с несколькими файлами.','Реальные результаты SVGO 4.1.0: сравнение gzip и исходного размера.','Назначайте коллекцию и цветные теги при добавлении.','Фильтруйте свои SVG по коллекциям, тегам и источникам.','Включайте тёмную тему и проверяйте рисунок крупно.']
def render(n):
 dark=n==5;loaded=n>0;opt=n>1;coll=n>=4
 fg='#f3f2f0' if dark else '#292724'; muted='#aaa9a5' if dark else '#777773'; app='#272728' if dark else '#ffffff'; side='#333334' if dark else '#eeedeb'; line='#47474a' if dark else '#dcdad8'; group='#363637' if dark else '#f4f4f3'; blue='#007aff'; green='#83d49b' if dark else '#31935c'
 im=Image.new('RGB',(1280,720),'#ede4d8');g=ImageDraw.Draw(im)
 def rect(box,r,fill,outline=None,w=1):g.rounded_rectangle(box,r,fill,outline,w)
 def t(x,y,s,size=14,color=None,b=False,anchor=None):
  f=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',size) if any(c in s for c in '＋▣✧◉☀☾▤━●▦≡⋯ⓘ⚠⌄✓↻') else font(size,b)
  s=s.replace('＋','+')
  g.text((x,y),s,font=f,fill=color or fg,anchor=anchor)
 def l(x1,y1,x2,y2,c=line,w=1):g.line((x1,y1,x2,y2),fill=c,width=w)
 def pic(id,x,y,sz,opt=False):
  p=Image.open('demo-render/'+id+('-optimized' if opt else '')+'.png').convert('RGBA');p.thumbnail((sz,sz));im.paste(p,(x+(sz-p.width)//2,y+(sz-p.height)//2),p)
 im.paste(icon,(49,24),icon);t(99,32,'svgoshnik',20,'#332b24',True);t(99,56,'0.9.0 Beta',10,'#7c7065')
 g.text((640,45),titles[n],font=ImageFont.truetype(serif,34),fill='#352b24',anchor='mm');t(1231,42,'SVGO 4.1.0',12,'#786d63',anchor='rm')
 rect((49,92,1231,653),19,app,'#c7beb2');rect((50,93,270,652),17,side);g.rectangle((250,93,270,652),fill=side);l(270,93,270,652)
 for j,c in enumerate(['#ff625e','#f9be40','#5bc252']):g.ellipse((66+j*21,107,79+j*21,120),fill=c)
 sy=154
 def side_label(s): 
  nonlocal sy
  t(66,sy,s,12,muted,True);sy+=24
 def side_row(s,num=None,active=False,mark=None):
  nonlocal sy
  if active:rect((58,sy-4,262,sy+28),7,blue)
  g.rounded_rectangle((70,sy+5,82,sy+17),3,outline='#fff' if active else blue,width=2)
  t(94,sy+2,s,13,'#fff' if active else fg,active)
  if num is not None:t(253,sy+4,str(num),12,'#fff' if active else muted,anchor='ra')
  sy+=35
 side_label('Библиотека');side_row('Все файлы',3 if loaded else 0,not coll);side_row('Оптимизированные',3 if opt else 0);side_row('В очереди',3 if loaded and not opt else 0);side_row('Ошибки',0);sy+=5;side_label('Источники');side_row('Noun Project');side_row('Вручную',3 if loaded else 0);sy+=5;side_label('Коллекции　　　　　　　　 +');side_row('Без коллекции',3 if loaded and not coll else 0);side_row('Базовые',3 if coll else 0,coll);sy+=4;side_label('Теги');rect((69,sy,132,sy+20),5,'#e1edda');t(76,sy+3,'иконки',10,'#4e7542');t(253,sy+4,'3' if coll else '0',12,muted,anchor='ra')
 # Top toolbar and footer
 l(271,144,1230,144);t(288,109,'svgoshnik',14,fg,True)
 rect((894,102,1070,135),17,group);t(913,109,'＋     ▣      ✧     ◉',16,fg)
 rect((1083,102,1152,135),17,group);t(1096,109,'☀    ☾',15,fg)
 rect((1166,102,1215,135),17,group);t(1190,119,'▤',17,fg,anchor='mm')
 l(904,145,904,620);l(271,193,1230,193);t(289,161,'Базовые' if coll else 'Все файлы',16,fg,True);t(881,162,'━●━━   ▦ ≡',14,muted,anchor='ra');t(921,161,'Оптимизация',15,fg,True);t(1214,162,'⋯',18,muted,anchor='ra')
 # inspector
 rect((918,209,1216,402),12,group)
 t(932,220,'Общие настройки',13,fg,True)
 for j,(s,on) in enumerate([('Показать оригиналы',False),('Сравнивать gzip',True),('Форматировать SVG',False),('Многопроходная оптимизация',False)]):
  y=246+j*23;rect((932,y,946,y+14),3,blue if on else ('#565658' if dark else '#dadada')); 
  if on:t(939,y+7,'✓',12,'white',True,'mm')
  t(955,y-1,s,12);t(1201,y,'ⓘ',12,muted,anchor='ra')
 for j,(s,v) in enumerate([('Точность чисел',3),('Точность трансформаций',5)]):
  y=340+j*28;t(932,y,s,11);t(1200,y,str(v),12,muted,anchor='ra');rect((933,y+18,1201,y+22),2,'#696969' if dark else '#d8d8d8');rect((933,y+18,933+int(268*v/8),y+22),2,blue);g.ellipse((927+int(268*v/8),y+12,939+int(268*v/8),y+26),fill='#fff')
 rect((918,414,1216,563),12,group);t(932,426,'Профили оптимизации',13,fg,True);rect((931,452,1203,478),6,app,line);t(940,458,'Стандартный',12);t(1194,458,'⌄',12,muted,anchor='ra')
 for j,(s,on) in enumerate([('Удалить комментарии',True),('Сортировать атрибуты',True),('Удалить title',False)]):
  y=490+j*22;rect((932,y,946,y+14),3,blue if on else '#a9a9a9'); 
  if on:t(939,y+7,'✓',12,'white',True,'mm')
  t(955,y-1,s,12);t(1201,y,'⚠' if not on else 'ⓘ',12,'#e38a36' if not on else muted,anchor='ra')
 # gallery
 if not loaded:
  t(587,325,'+',76,'#b0aba6',False,'mm');t(587,389,'Добавьте SVG',22,'#68635d',True,'mm');t(587,423,'Перетащите файлы сюда',13,'#928c85',False,'mm')
 elif n==5:
  rect((288,209,885,573),12,group)
  for yy in range(220,567,12):
   for xx in range(300,880,12):g.ellipse((xx,yy,xx+1,yy+1),fill='#505050')
  pic('flower',471,263,232,True);t(304,584,'flower.svg',13,fg,True);t(876,584,'413 Б → 353 Б    −14.5%',13,green,True,'ra')
 else:
  for i,x in enumerate(data):
   x0=288+i*200;y0=222
   rect((x0,y0,x0+188,449),10,group,blue if n==3 else line,2 if n==3 else 1);rect((x0+9,y0+9,x0+179,y0+135),6,app)
   for yy in range(y0+17,y0+133,11):
    for xx in range(x0+15,x0+173,11):g.ellipse((xx,yy,xx+1,yy+1),fill='#dedbd7')
   pic(x['id'],x0+30,y0+15,125,opt);t(x0+11,y0+145,x['name'],13,fg,True);size=str(x['originalBytes'])+' Б'+(' → '+str(x['optimizedBytes'])+' Б' if opt else '');t(x0+11,y0+166,size,11,muted)
   if opt:t(x0+11,y0+183,'−'+str(round((1-x['optimizedBytes']/x['originalBytes'])*100,1))+'%',11,green,True)
   rect((x0+11,y0+204,x0+52,y0+220),4,'#e6e2ef');t(x0+15,y0+205,'-mnl',10,'#685191')
   if coll:rect((x0+58,y0+204,x0+112,y0+220),4,'#e0ebdb');t(x0+63,y0+205,'иконки',10,'#4d7341');t(x0+11,y0+235,'Базовые',11,muted)
  if n==3:
   rect((430,290,758,507),13,app,'#b9b9b9',2);t(447,306,'Добавить в коллекцию',17,fg,True);t(447,342,'Коллекция',12,muted);rect((447,360,742,391),6,group,line);t(457,368,'Базовые',13);t(447,405,'Теги',12,muted);rect((447,424,742,454),6,group,line);rect((457,430,515,448),5,'#e0ebdb');t(463,432,'иконки',10,'#4d7341');rect((640,468,742,494),6,blue);t(691,481,'Добавить',12,'white',True,'mm')
 l(270,620,1230,620);t(288,629,'✓ 3 готово' if opt else '3 в очереди' if loaded else '0 готово',12,muted)
 if opt:
  a=sum(x['originalGzip'] for x in data);b=sum(x['optimizedGzip'] for x in data);t(885,629,f'gzip  {a} Б → {b} Б   −{(1-b/a)*100:.1f}%',12,green,True,'ra')
 t(1214,629,'● SVGO 4.1.0     ↻ Проверить',12,muted,anchor='ra')
 t(640,679,caps[n]+' · Иллюстрация интерфейса',13,'#796d61',False,'mm')
 im.save('demo-render/frame'+str(n)+'.png')
for n in range(6):render(n)
