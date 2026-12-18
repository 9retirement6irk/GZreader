import os
import sys

from .server import main

# Keep new data and temporary files private from the first write.
os.umask(0o077)
sys.exit(main())
