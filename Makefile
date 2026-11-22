MPL=mpl
FLAGS=-default-type int64 -default-type word64

# Rebuild when any source or compile list changes.
SRC=$(wildcard src/*.sml src/*/*.sml)

.PHONY: data clean

main: main.mlb $(SRC)
	$(MPL) $(FLAGS) main.mlb

test: test.mlb $(SRC) tests/test.sml
	$(MPL) $(FLAGS) test.mlb

# Convert every network folder in data/raw/ (TNTP -> data/processed/).
data:
	@for d in data/raw/*/; do \
		python3 scripts/convert_tntp.py "$$d" || exit 1; \
	done

clean:
	rm -f main test
