#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Takes the tables that epiano.c reads out of the original's (PROVENANCE.md):

	python3 tables.py FRODHES > ../tables.h

FRODHES: its repository, at the commit of PROVENANCE.md. How the original makes them, from the physics, is in its tools/gen_rhodes.py, tone_level.py,
drive_makeup.py and rh_top.py.
"""
import re
import sys

Files = {
    "rhodes_tables.h": """RH_KEYS RH_PULSE RH_PRATE_B RH_PRATE RH_PAMP RH_PDRV RH_PGF RH_PLEV RH_DRV_IB RH_DYT RH_KNQ RH_KAP_X RH_VPOS_I RH_VPOS_F
        RH_VLAY_I RH_VLAY_W RH_TYPE RH_FAM_SH RH_TYPE_FG RH_TYPE_FGK_T RH_TOFF_K_T RH_TSW_T RH_TONE_LO_T RH_BARK_KW RH_TYPE_VTK_T RH_TOP_K
        #RH_KEY_LO #RH_NKEY #RH_NM #RH_NLAYER #RH_PLEN #RH_NANCH #RH_TOFF_K0 #RH_TOFF_N #RH_TSW_K0 #RH_TSW_N #RH_HD_KLO #RH_HD_KFULL
        #RH_OFF_MAX""",
    "rh_tone_g.h": "#RH_TG_SH #RH_TG_O_LO #RH_TG_N #RH_TONE_W_Q RH_TONE_A RH_TONE_W",
    "rh_drive_mk.h": "RH_DRV_MK",
    "rh_top.h": "RH_TOP_R RH_TOP_G RH_TOP_S",
}

print("""/* SPDX-License-Identifier: GPL-3.0-only */
/* Copyright (C) 2026 Leonardo Mirabal (Frodhes) */
/* Made by tools/tables.py from the tables of Frodhes: not edited by hand. What they are: PROVENANCE.md */""")
for name, wanted in Files.items():
    text = re.sub(r"/\*.*?\*/", "", open(sys.argv[1] + "/firmware/gen/" + name).read(), flags=re.S)
    wanted = wanted.split()
    for w in [w for w in wanted if w[0] == "#"] + [w for w in wanted if w[0] != "#"]:
        if w[0] == "#":
            print("#define %s %s" % (w[1:], re.search(r"^#define %s\s+(\S.*?)\s*$" % w[1:], text, re.M).group(1)))
            continue
        found = re.search(r"^static const [^\n=]*\b%s\[.*?;" % w, text, re.M | re.S).group(0)
        print(re.sub(r"[ \t]+\n", "\n", found))
