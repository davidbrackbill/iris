app:
	@sh prepare.sh || echo "warning: Building without foliate-js"
	mkdir -p Iris.app/Contents/MacOS Iris.app/Contents/Resources
	swiftc -module-cache-path /tmp/iris-cache -parse-as-library -module-name Iris Sources/Iris/*.swift -o Iris.app/Contents/MacOS/Iris
	cp Info.plist Iris.app/Contents/
	cp Iris.icns Iris.app/Contents/Resources/
	ditto web Iris.app/Contents/Resources/web
	codesign --force --sign - Iris.app

.PHONY: install
install:
	codesign --verify --deep --strict Iris.app
	ditto Iris.app /Applications/Iris.app
