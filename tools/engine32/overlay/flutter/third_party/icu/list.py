import os, sys
b = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'source', sys.argv[1])
for f in sorted(os.listdir(b)):
    if f.endswith('.cpp'): print('source/%s/%s' % (sys.argv[1], f))
