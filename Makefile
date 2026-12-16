MPL=mpl
FLAGS=-default-type int64 -default-type word64

# Rebuild when any source or compile list changes.
SRC=$(wildcard src/*.sml src/*/*.sml)

.PHONY: data data-large clean

main: main.mlb $(SRC)
	$(MPL) $(FLAGS) main.mlb

# Convert every network folder in data/raw/ (TNTP -> data/processed/).
data:
	@for d in data/raw/*/; do \
		python3 scripts/convert_tntp.py "$$d" || exit 1; \
	done

# Convert the large benchmark networks, whose raw files are in
# Data/Raw/TransportationNetworks-master/ (TNTP -> data/processed/).
LARGE_RAW=Data/Raw/TransportationNetworks-master
data-large:
	@for d in Berlin-Center Birmingham-England Philadelphia Sydney; do \
		python3 scripts/convert_tntp.py "$(LARGE_RAW)/$$d" || exit 1; \
	done

clean:
	rm -f main
