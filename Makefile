build_ts = scripts/build_ts.sh

version:
	./scripts/set-version.sh $(VERSION)
tag:
	./scripts/tag.sh
release:
	./scripts/tag.sh
vimdocs:
	./scripts/vimdocs.sh

watch_ts:
	@while sleep 0.1; do find . -name '*.ts' | entr -d -c $(build_ts); done
