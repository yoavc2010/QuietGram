.PHONY: project check build
project:
	mkdir -p QuietGram.xcodeproj
	cp project.pbxproj QuietGram.xcodeproj/project.pbxproj
check:
	mkdir -p .build
	swiftc Route.swift Checks.swift -o .build/checks
	.build/checks
	swiftc LivePlan.swift LiveChecks.swift -o .build/live-checks
	.build/live-checks
build: project
	xcodebuild -project QuietGram.xcodeproj -scheme QuietGram -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build
