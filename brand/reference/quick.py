import sys; sys.path.insert(0,'.')
from PIL import Image
import marks, sdf
row=Image.new('RGB',(3*520+40,1000),(40,40,44))
for i,d in enumerate('ABC'):
    row.paste(marks.icon_tile(d,512).image(True),(10+i*520,10))
    row.paste(marks.icon_tile(d,256,tint='light').image(True),(10+i*520,530))
c=sdf.Canvas(1500,300,bg=marks.INK['black'])
w=marks.wordmark(c,60,220,130,marks.INK['white'],marks.INK['cyan'])
print(w)
row.paste(c.image(True).resize((750,150)),(300,800))
row.save('quick.png')
