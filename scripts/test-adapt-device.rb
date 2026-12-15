# SPDX-License-Identifier: GPL-3.0-or-later
require 'minitest/autorun'
require 'stringio'
require_relative 'heybuds-adapt'

class AssistantTest < Minitest::Test
  Assistant = HeyBudsAssistant
  MODEL = 'Example Buds 3'
  ADDRESS = (['1A'] * 6).join(':')

  def report(*fields)
    { 'SPBluetoothDataType' => [{
      'device_connected' => fields.map do |info|
        { MODEL => { 'device_address' => ADDRESS, 'device_serialNumber' => 'PRIVATE',
                     'device_firmwareVersion' => 'PRIVATE' }.merge(info) }
      end,
      'device_not_connected' => [{ 'PRIVATE' => { 'device_address' => '23' * 6 } }]
    }] }
  end

  def setup
    @directory = Dir.mktmpdir
    Dir.mkdir(File.join(@directory, 'Downloads'))
  end

  def teardown
    FileUtils.remove_entry_secure(@directory)
  end

  def simulate(reports, answers, demo: false)
    output = StringIO.new
    assistant = Assistant.new(english: true, demo: demo, input: StringIO.new(answers), output: output)
    scan = lambda { Assistant.connected(reports.shift || flunk('Unexpected scan')) }
    Dir.stub(:home, @directory) do
      if demo
        assistant.run
      else
        assistant.stub(:scan, scan) { assistant.run }
      end
    end
    output.string
  end

  def files
    Dir.glob(File.join(@directory, 'Downloads', '*', '*')).sort
  end

  def test_generated_profile_contains_only_common_fields_and_no_private_data
    first = report('device_batteryLevelLeft' => '0%', 'device_batteryLevelRight' => 100, 'device_batteryLevelCase' => 35)
    second = report('device_address' => '1a' * 6, 'device_batteryLevelRight' => '98%', 'device_batteryLevelLeft' => 2)
    text = simulate([first, second], "\n0\n9\n1\n#{MODEL}\n\ny\ny\n")
    assert_includes text, 'Left 0%'
    assert_equal 2, files.length
    profile = JSON.parse(File.read(files.find { |f| f.end_with?('.json') }))
    assert_equal({ 'model' => MODEL, 'battery' => %w[left right] }, profile)
    assert files.any? { |f| f.end_with?('PR.md') }
    files.each { |f| refute_match(/PRIVATE|#{ADDRESS}|#{'1a' * 6}|98%/i, File.read(f)) }
  end

  def test_partial_data_cannot_turn_into_false_support
    first = report('device_batteryLevelMain' => true, 'device_batteryLevelCase' => 65)
    second = report('device_batteryLevelLeft' => '255%', 'device_batteryLevelCase' => 65)
    simulate([first, second], "\n1\n#{MODEL}\n\ny\n")
    assert_equal ['Issue.md'], files.map { |path| File.basename(path) }
    refute_match(/PRIVATE|#{ADDRESS}/, File.read(files.first))
  end

  def test_ambiguous_or_changed_identity_never_exports
    one = report('device_batteryLevelMain' => '45%')
    two = report({}, { 'device_address' => '34' * 6 })
    assert_includes simulate([two], "\n1\nq\n"), 'Ambiguous'
    [report, two, report({}, {}), report('device_address' => '34' * 6)].each do |changed|
      assert_raises(Assistant::Error) { simulate([one, changed], "\n1\n#{MODEL}\n\ny\ny\n") }
    end
    assert_empty files
  end

  def test_cancel_demo_and_private_names
    one = report('device_batteryLevelMain' => 12)
    assert_raises(Assistant::Error) { simulate([one], "\n1\nPersonal nickname\n") }
    [ADDRESS, ADDRESS.tr(':', '-'), 'aB' * 6, '123456789', 'foo.local', "Name\e[31m", 'a@b.com', 'Headphones'].each do |name|
      refute Assistant.public_model?(name)
    end
    assert Assistant.public_model?('星光耳机 Pro+')
    assert_includes simulate([one, one], "\n1\n#{MODEL}\n\ny\nn\n"), '"main"'
    simulate([one, one], "\n1\n#{MODEL}\n\nn\ny\n")
    simulate([], "\n1\n#{MODEL}\n\ny\ny\n", demo: true)
    simulate([report, one], "\n\nq\n")
    assert_empty files
  end

  def test_aggregate_is_not_a_left_reading
    [nil, false, -1, 101, 9.5, '20%%', '7%5%', 'x5'].each do |value|
      assert_empty Assistant.levels('device_batteryLevelMain' => value)
    end
    assert_equal({ 'main' => 0 }, Assistant.levels('device_batteryLevelMain' => '0%'))
    assert_equal({ 'right' => 8 }, Assistant.levels('device_batteryLevelMain' => 90, 'device_batteryLevelRight' => 8))
    assert_empty Assistant.connected(report('device_address' => 'not a device'))
    assert_empty Assistant.connected(report('device_minorType' => 'Keyboard'))
    assert_empty Assistant.connected(report('device_majorType' => 'Computer'))
    assert_raises(JSON::ParserError) { Assistant.connected({}) }
  end
end
