#
# The core epiano: an electric piano, by a physical model of its tines (included by ../../Makefile)
#

# GPL-3.0-only: engine/, after Frodhes. All else is "version 3 or later", and so is a kernel without this synth

OBJS += $(addprefix cores/epiano/,tonegenerator.o engine/epiano.o)
