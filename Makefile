PERIPHS := bashi brahmaputra dotara karnaphuli proloy shikol spondon

.PHONY: test clean $(PERIPHS)

# Each testbench stops with $fatal on a mismatch, so a non-zero exit means failure
test:
	@ fail=0; \
	for p in $(PERIPHS); do \
		log=$$(mktemp); \
		if $(MAKE) -s -C $$p run > $$log 2>&1; then \
			echo "  PASS  $$p"; rm -f $$log; \
		else \
			echo "  FAIL  $$p (log: $$log)"; tail -n 12 $$log | sed 's/^/        /'; fail=1; \
		fi; \
	done; \
	exit $$fail

clean:
	@ for p in $(PERIPHS); do $(MAKE) -s -C $$p clean; done
