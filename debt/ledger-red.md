Fetching https://github.com/mattt/swift-toml.git from cache
Fetching https://github.com/apple/swift-argument-parser.git from cache
Fetched https://github.com/mattt/swift-toml.git from cache (0.55s)
Fetched https://github.com/apple/swift-argument-parser.git from cache (0.58s)
Computing version for https://github.com/mattt/swift-toml.git
Computed https://github.com/mattt/swift-toml.git at 2.0.0 (0.93s)
Computing version for https://github.com/apple/swift-argument-parser.git
Computed https://github.com/apple/swift-argument-parser.git at 1.8.2 (0.28s)
Creating working copy for https://github.com/mattt/swift-toml.git
Working copy of https://github.com/mattt/swift-toml.git resolved at 2.0.0
Creating working copy for https://github.com/apple/swift-argument-parser.git
Working copy of https://github.com/apple/swift-argument-parser.git resolved at 1.8.2
Building for debugging...
[Computing dependencies]
[Pre-planning 1 / 999]
[Planning deferred tasks]
[1 / 596]
[263 / 596]
[271 / 603] ArgumentParserToolInfo
[278 / 604] TOML
[294 / 685]
[308 / 706]
[316 / 706]
[324 / 706] CTomlPlusPlus
[331 / 706]
[342 / 706]
[344 / 706]
[346 / 706]
[348 / 706]
[372 / 706] CoworkFiles
[383 / 706] TOML
[399 / 706] TOML-product
[404 / 709] ArgumentParser
[409 / 729] TOML
[431 / 768] CoworkTransport
[438 / 768] CoworkTransport
[471 / 768] CoworkConfig
[482 / 768] CoworkConfig
[489 / 769]
[492 / 769] CoworkConfig
[513 / 788] CoworkWorkers
[521 / 790] CoworkWorkers
[542 / 828] CoworkBackends
[562 / 828] CoworkRegistry
[577 / 830] CoworkRegistry
[577 / 830] CoworkBackends
[579 / 830] CoworkToolKit
[604 / 865] CoworkDaemon
[619 / 865] CoworkDaemon
[632 / 867] CoworkDaemon
[651 / 886] RegistryProbe-product
[661 / 887] CoworkMCP
[682 / 906] RegistryProbe-product
[694 / 908] CoworkTools
[694 / 908] RegistryProbe-product
[717 / 930] CoworkCLI
[732 / 931] CoworkCLI
[733 / 932] MCPProbe-product
[737 / 932] cowork-product
[741 / 955] cowork-product
[743 / 955]
[764 / 955] TestSupport
[765 / 955] TestSupport
[795 / 955] TestSupport
[835 / 967] CoworkToolKitTests-product
[844 / 983] CoworkMCPTests-product
[853 / 1014] CoworkBackendsTests-product
[859 / 1052] CoworkTransportTests-product
[871 / 1128] CoworkConfigTests-product
[875 / 1166] CoworkBackendsTests-product
[894 / 1166] CoworkWorkersTests-product
[900 / 1166] CoworkWorkersTests-product
[915 / 1166] CoworkRecordsTests-product
[926 / 1166] CoworkWorkersTests-product
[931 / 1166] CoworkTransportTests-product
[933 / 1166] CoworkWorkersTests-product
[953 / 1166] CoworkTransportTests-product
[956 / 1166] CoworkToolsTests-product
[958 / 1166] CoworkToolsTests-product
[960 / 1166] CoworkToolsTests-product
[969 / 1166] CoworkToolsTests-product
[972 / 1166] CoworkToolsTests-product
[975 / 1166] CoworkToolsTests-product
error: SwiftCompile normal arm64 /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/OutputAttestationsTests.swift failed with a nonzero exit code. Command line:     cd /Users/adamcarter/repos
    builtin-SwiftPerFileCompile OutputAttestationsTests.swift
/Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/OutputAttestationsTests.swift:13:46: error: extra arguments at positions #6, #7, #8, #9 in call
11 |   @Test func fields() async throws {
12 |     let daemon = MemoryToolDaemon()
13 |     await daemon.setResult(.output(OutputPage(bytes: Data(), offset: 0, nextOffset: nil, droppedBytes: 0, sealed: true, redactions: 4, generation: "seal", flushed: true, endCause: "cancelled")))
   |                                              `- error: extra arguments at positions #6, #7, #8, #9 in call
14 |     let tool = try #require(writeTools(daemon: daemon, session: "s").first { $0.name == "dispatch_output" })
15 |     let result = await tool.call(arguments: ["id": .string(ToolsRig.id), "source": "stdout"])

CoworkDaemon.OutputPage.init:2:8: note: 'init(bytes:offset:nextOffset:droppedBytes:sealed:)' declared here
1 | struct OutputPage {
2 | public init(bytes: Data, offset: Int, nextOffset: Int?, droppedBytes: Int, sealed: Bool)}
  |        `- note: 'init(bytes:offset:nextOffset:droppedBytes:sealed:)' declared here
3 |
Failed frontend command:
/Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend -frontend -c /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/DerivedSources/test_entry_point.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/AdvertisesOnlyRegisteredReadToolsTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/AskWaitsForParentAnswerTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/BackendsDescribeLoadedConfigurationTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/CancelReceivesCorrelatedResultTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/ChildFinishRecordsReportTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/ClosedVocabulariesRefuseInvalidValuesTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/DaemonClientCorrelatesAnswersTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/FiltersKeepExactScopeAndSpellingTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/ModelsReportAvailableCatalogueTests.swift -primary-file /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/OutputAttestationsTests.swift -primary-file /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/OutputPagesDaemonStreamsTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/ParentFinishClaimsExpectedTurnTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/ProjectsRetainedLaunchEvidenceTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/ProveNeverInventsEvidenceTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/ReplyNamesExactlyOneCounterTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/ResumeUsesFollowUpTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/RetriesCompletedCancellationTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/RoleToolsTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/ShowedAcknowledgesObservedCountTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/StartPreservesLaunchChoicesTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/StatusReportsDurableAndConversationFactsTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/TagsPageOneStableObservationTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/TellRecordsWorkerMessageTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/WaitPreservesReasonAndDefaultBoundTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/WriteAsksPreserveLegacyDecodingTests.swift /Users/adamcarter/repos/cowork-debt-ledger/Tests/CoworkToolsTests/WriteRegistryComposesSixteenNamesTests.swift -emit-dependencies-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputAttestationsTests.d -emit-const-values-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputAttestationsTests.swiftconstvalues -emit-reference-dependencies-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputAttestationsTests.swiftdeps -serialize-diagnostics-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputAttestationsTests.dia -emit-dependencies-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputPagesDaemonStreamsTests.d -emit-const-values-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputPagesDaemonStreamsTests.swiftconstvalues -emit-reference-dependencies-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputPagesDaemonStreamsTests.swiftdeps -serialize-diagnostics-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputPagesDaemonStreamsTests.dia -target arm64-apple-macos15.0 -module-can-import-version Testing 2084 0 -module-can-import-version XCTest 25228 0 -disable-cross-import-overlay-search -swift-module-cross-import Testing /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Frameworks/Testing.framework/Modules/Testing.swiftcrossimport/AppKit.swiftoverlay -swift-module-cross-import Testing /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Frameworks/Testing.framework/Modules/Testing.swiftcrossimport/CoreGraphics.swiftoverlay -swift-module-cross-import Testing /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Frameworks/Testing.framework/Modules/Testing.swiftcrossimport/CoreImage.swiftoverlay -swift-module-cross-import Testing /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Frameworks/Testing.framework/Modules/Testing.swiftcrossimport/CoreTransferable.swiftoverlay -swift-module-cross-import Testing /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Frameworks/Testing.framework/Modules/Testing.swiftcrossimport/Foundation.swiftoverlay -load-resolved-plugin /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libFoundationMacros.dylib\#/Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/bin/swift-plugin-server\#FoundationMacros -load-resolved-plugin /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libObservationMacros.dylib\#/Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/bin/swift-plugin-server\#ObservationMacros -load-resolved-plugin /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftMacros.dylib\#/Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/bin/swift-plugin-server\#SwiftMacros -load-resolved-plugin /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib\#\#TestingMacros -disable-implicit-swift-modules -Xcc -fno-implicit-modules -Xcc -fno-implicit-module-maps -explicit-swift-module-map-file /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/CoworkToolsTests-dependencies-1.json -Xllvm -aarch64-use-tbi -enable-objc-interop -stack-check -sdk /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.0.sdk -I /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Products/Debug -Isystem /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib -F /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Products/Debug/PackageFrameworks -F /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Products/Debug -F /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Frameworks -module-cache-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/SwiftExplicitPrecompiledModules -no-color-diagnostics -Xcc -fno-color-diagnostics -enable-testing -g -debug-info-format\=dwarf -dwarf-version\=5 -warnings-as-errors -warnings-as-errors -swift-version 6 -Onone -D SWIFT_PACKAGE -D DEBUG -D Xcode -serialize-debugging-options -enable-experimental-feature DebugDescriptionMacro -empty-abi-descriptor -validate-clang-modules-once -clang-build-session-file /Users/adamcarter/repos/cowork-debt-ledger/.build/out/ModuleCache.noindex/Session.modulevalidation -Xcc -working-directory -Xcc /Users/adamcarter/repos -enable-anonymous-context-mangled-names -file-compilation-dir /Users/adamcarter/repos -Xcc -fmodule-map-file\=/Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/GeneratedModuleMaps/CTomlPlusPlus.modulemap -Xcc -D_LIBCPP_HARDENING_MODE\=_LIBCPP_HARDENING_MODE_DEBUG -Xcc -ivfsstatcache -Xcc /Users/adamcarter/repos/cowork-debt-ledger/.build/out/SDKStatCaches.noindex/macosx27.0-26A425-a0facfad118c1a7a18f0aad9463f65496a22442a12e9d48fe1a705f55a1adfc4.sdkstatcache -Xcc -fmodules-prune-interval\=86400 -Xcc -fmodules-prune-after\=345600 -Xcc -I/Users/adamcarter/repos/cowork-debt-ledger/.build/checkouts/swift-toml/Sources/CTomlPlusPlus/include -Xcc -I/Users/adamcarter/repos/cowork-debt-ledger/.build/out/Products/Debug/include -Xcc -I/Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/DerivedSources-normal/arm64 -Xcc -I/Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/DerivedSources/arm64 -Xcc -I/Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/DerivedSources -Xcc -DSWIFT_PACKAGE -Xcc -DDEBUG\=1 -no-auto-bridging-header-chaining -module-name CoworkToolsTests -package-name cowork_debt_ledger -const-gather-protocols-file /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/CoworkToolsTests_const_extract_protocols.json -disable-clang-spi -clang-target arm64-apple-macos27.0 -target-sdk-version 27.0 -target-sdk-name macosx27.0 -in-process-plugin-server-path /Applications/Xcode-27.0.0-Release.Candidate.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/libSwiftInProcPluginServer.dylib -parse-as-library -o /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputAttestationsTests.o -o /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputPagesDaemonStreamsTests.o -debug-module-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out/Intermediates.noindex/cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/CoworkToolsTests.swiftmodule -index-unit-output-path /cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputAttestationsTests.o -index-unit-output-path /cowork.build/Debug/CoworkToolsTests-p.build/Objects-normal/arm64/OutputPagesDaemonStreamsTests.o -index-store-path /Users/adamcarter/repos/cowork-debt-ledger/.build/out -index-system-modules
error: Build failed
error: fatalError
