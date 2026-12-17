test_devices = executable('test-devices', [daemon_core_sources, hidpp_sources,
                          files('FakeHidpp.vala', 'FakeBackend.vala', 'TestDevices.vala')],
                          dependencies: daemon_deps)
test('devices', test_devices, timeout: 60)

# The service with pretend hardware, to try the user interface against
executable('oculus-devicesd-fake', [daemon_core_sources, files('FakeBackend.vala', 'FakeMain.vala')],
           dependencies: daemon_deps)
