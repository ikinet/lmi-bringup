PY ?= python3

.PHONY: check check-syntax check-secrets check-links

check: check-syntax check-secrets check-links
	@echo ""
	@echo "全部通过。"

check-syntax:
	@echo "== 语法 =="
	@scripts/check-syntax.sh

check-secrets:
	@echo "== 脱敏 =="
	@$(PY) scripts/check_secrets.py

check-links:
	@echo "== 文档链接 =="
	@$(PY) scripts/check_links.py
