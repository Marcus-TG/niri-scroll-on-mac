UID   := $(shell id -u)
LABEL := com.marcus.niri-scroll
# Self-signed cert in the login keychain: gives the binary a stable identity
# across rebuilds so the Accessibility grant survives. Falls back to ad-hoc.
SIGN_ID := $(shell security find-certificate -c "niri-scroll signing" >/dev/null 2>&1 && echo niri-scroll signing || echo -)
BIN   := $(HOME)/.local/bin/niri-scroll
PLIST := $(HOME)/Library/LaunchAgents/$(LABEL).plist

build: build/niri-scroll

build/niri-scroll: Sources/main.swift
	mkdir -p build
	swiftc -O -o build/niri-scroll Sources/main.swift
	codesign --force --sign "$(SIGN_ID)" --identifier $(LABEL) build/niri-scroll

install: build
	mkdir -p $(HOME)/.local/bin $(HOME)/Library/LaunchAgents $(HOME)/Library/Logs
	-launchctl bootout gui/$(UID)/$(LABEL) 2>/dev/null
	cp build/niri-scroll $(BIN)
	sed -e 's|@BIN@|$(BIN)|g' -e 's|@HOME@|$(HOME)|g' $(LABEL).plist.in > $(PLIST)
	launchctl bootstrap gui/$(UID) $(PLIST)
	@echo "Installed and started. Grant Accessibility permission if prompted."

restart:
	launchctl kickstart -k gui/$(UID)/$(LABEL)

uninstall:
	-launchctl bootout gui/$(UID)/$(LABEL) 2>/dev/null
	rm -f $(PLIST) $(BIN)

status:
	launchctl print gui/$(UID)/$(LABEL) | head -20

logs:
	tail -f $(HOME)/Library/Logs/niri-scroll.log

clean:
	rm -rf build

# One-time: create the self-signed "niri-scroll signing" cert in the login
# keychain so the Accessibility grant survives rebuilds (see README).
cert:
	@if security find-certificate -c "niri-scroll signing" >/dev/null 2>&1; then \
		echo "Certificate 'niri-scroll signing' already exists."; \
	else \
		tmp=$$(mktemp -d); \
		openssl req -x509 -newkey rsa:2048 -keyout $$tmp/key.pem -out $$tmp/cert.pem -days 3650 \
			-nodes -subj "/CN=niri-scroll signing" \
			-addext "extendedKeyUsage=codeSigning" -addext "keyUsage=digitalSignature" && \
		openssl pkcs12 -export -out $$tmp/cert.p12 -inkey $$tmp/key.pem -in $$tmp/cert.pem \
			-passout pass:nirisign -name "niri-scroll signing" && \
		security import $$tmp/cert.p12 -k $(HOME)/Library/Keychains/login.keychain-db \
			-P nirisign -T /usr/bin/codesign; \
		rm -rf $$tmp; \
		echo "Certificate created. Run 'make install' to sign with it."; \
	fi

.PHONY: build install restart uninstall status logs clean cert
