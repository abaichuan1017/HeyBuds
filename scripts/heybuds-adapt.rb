#!/usr/bin/ruby
# SPDX-License-Identifier: GPL-3.0-or-later
# Standalone macOS wizard. Keep all dependencies in the system Ruby library.
require 'json'
require 'open3'
require 'tmpdir'
require 'digest'

class HeyBudsAssistant
  class Error < StandardError; end
  Device = Struct.new(:name, :address, :levels)
  PARTS = { 'left' => 'Left', 'right' => 'Right', 'case' => 'Case', 'main' => 'Main' }.freeze
  LABELS = { 'left' => '左耳', 'right' => '右耳', 'case' => '充电盒', 'main' => '耳机' }.freeze
  REPO = 'https://github.com/abaichuan1017/HeyBuds'

  def initialize(english: false, demo: false, input: $stdin, output: $stdout)
    @english, @demo, @input, @output = english, demo, input, output
  end

  def t(zh, en)
    @english ? en : zh
  end

  def ask(zh, en)
    @output.print t(zh, en) + ' '
    @output.flush
    answer = @input.gets&.strip
    throw :stop if !answer || answer.downcase == 'q'
    answer
  end

  def confirm(zh, en)
    %w[y yes 是].include?(ask(zh + ' [y/N]', en + ' [y/N]').downcase)
  end

  def self.address(raw)
    return unless raw.is_a?(String) && raw.match?(/\A(?:[a-f0-9]{12}|[a-f0-9]{2}([:-])[a-f0-9]{2}(?:\1[a-f0-9]{2}){4})\z/i)
    raw.delete(':-').downcase
  end

  def self.levels(fields)
    values = {}
    PARTS.each do |part, suffix|
      value = fields["device_batteryLevel#{suffix}"]
      if value.is_a?(String)
        digits = value.strip.sub(/%\z/, '')
        next unless digits.match?(/\A[0-9]+\z/)
        value = digits.to_i
      end
      next unless value.is_a?(Numeric) && value.between?(0, 100) && value.to_i == value
      values[part] = value.to_i
    end
    # Match SystemBatterySnapshot. A single aggregate is never a left-ear reading.
    values.delete('main') if values.size > 1
    values
  end

  def self.connected(report)
    controllers = report['SPBluetoothDataType'] if report.is_a?(Hash)
    raise JSON::ParserError unless controllers.is_a?(Array)
    devices = []
    controllers.each do |controller|
      next unless controller.is_a?(Hash) && controller['device_connected'].is_a?(Array)
      controller['device_connected'].each do |entry|
        next unless entry.is_a?(Hash)
        entry.each do |name, fields|
          next unless fields.is_a?(Hash) && name.is_a?(String) && !name.strip.empty?
          address = self.address(fields['device_address'])
          next unless address
          type = [fields['device_majorType'], fields['device_minorType']].join(' ')
          next if type.match?(/mouse|keyboard|trackpad|gamepad|computer|peripheral|手机|电脑|鼠标|键盘|触控板/i)
          devices << Device.new(name, address, levels(fields))
        end
      end
    end
    devices
  end

  def scan
    return [Device.new('Example Buds 3', 'demo', { 'left' => 80, 'right' => 75, 'case' => 40 })] if @demo
    bytes, _, status = Open3.capture3('/usr/sbin/system_profiler', '-json', '-timeout', '10', 'SPBluetoothDataType')
    raise JSON::ParserError if !status.success? || bytes.bytesize > 2_000_000
    self.class.connected(JSON.parse(bytes))
  rescue JSON::ParserError, SystemCallError
    raise Error, t('读取失败。请检查终端的蓝牙权限，并在系统设置中确认设备已连接。',
                   'Could not read Bluetooth data. Check Terminal’s Bluetooth access and the connection in System Settings.')
  end

  def select_device
    devices = nil
    loop do
      devices ||= scan
      if devices.empty?
        @output.puts t('没有找到已连接的设备。请检查蓝牙连接和终端的蓝牙权限。', 'No connected device. Check Bluetooth and Terminal permissions.')
      end
      devices.each_with_index do |d, i|
        @output.puts "  #{i + 1}. #{d.name.gsub(/\p{C}/, '')[0, 80]}"
      end
      choice = ask('输入耳机或音箱的序号，回车重新查找。', 'Choose your headphones or speaker by number. Enter rescans.')
      if choice.empty?
        devices = nil
        next
      end
      unless choice.match?(/\A[1-9]\d{0,3}\z/) && choice.to_i <= devices.size
        @output.puts t('请输入列表中的序号。', 'Choose a number from the list.')
        next
      end
      device = devices[choice.to_i - 1]
      if devices.count { |d| d.address == device.address || d.name.casecmp?(device.name) } != 1
        ask('有重复的设备记录。请只连接一台同名设备，再回车重试。', 'Ambiguous device. Disconnect duplicates and press Enter.')
        devices = nil
        next
      end
      return device
    end
  end

  # Require a separately entered public product name. Never prefill it with a Bluetooth nickname.
  def self.public_model?(name)
    name.match?(/\A[\p{L}0-9][\p{L}0-9 +()._-]{2,63}\z/) &&
      name.match?(/\p{L}/) && !name.match?(/(?:[a-f0-9]{2}[-._ ]?){6}|\d{7}|\.local\z/i) &&
      !name.match?(/\A(?:headphones?|earbuds?|speaker|bluetooth audio|耳机|音箱)\z/i)
  end

  def preview(levels)
    text = levels.map { |part, value| "#{@english ? PARTS[part] : LABELS[part]} #{value}%" }
    @output.puts text.empty? ? t('macOS 未报告电量。', 'No battery data from macOS.') : text.join('  ·  ')
  end

  def draft(model, parts)
    version = IO.popen(['/usr/bin/sw_vers', '-productVersion'], &:read).strip
    if parts.empty?
      title = t("请求适配 #{model}", "Device support request for #{model}")
      observed = t('两次检查没有读到可重复确认的耳机电量。', 'No repeatable headphone battery data across two checks.')
    else
      title = t("为 #{model} 添加系统电量显示", "Add macOS battery support for #{model}")
      observed = t("两次均已核对#{parts.map { |part| LABELS[part] }.join('、')}电量。",
                   "Verified #{parts.join(', ')} battery readings in macOS twice.")
    end
    <<~TEXT
      ## #{title}

      - macOS #{version}
      - #{t('固件版本（请补充，未知可留空）', 'Firmware version (add if known)')}
      - #{t('使用出厂蓝牙名连接实机，在助手中进行两次检查。', 'Connected the device under its factory name and checked it twice in the assistant.')}
      - #{observed}
      - #{t('HeyBuds 构建和面板实测（请填写实际结果，未测可注明）', 'HeyBuds build and panel checks (add actual results or mark as untested)')}
      - #{t('助手未测试降噪、EQ 和品牌协议。', 'The assistant did not test noise control, EQ or proprietary commands.')}
    TEXT
  end

  def export(model, parts)
    profile = { 'model' => model, 'battery' => parts }
    if parts.empty?
      @output.puts t('4/4 两次读数没有可核对的耳机电量。可生成 Issue 草稿，供开发者跟进。', '4/4 No consistent headphone readings. You can save an issue draft.')
    else
      @output.puts t('即将生成的适配配置', 'Proposed profile'), JSON.pretty_generate(profile)
    end
    return if @demo
    @output.puts t('文件只保存在本机。已发布的 1.3 无法加载新配置。', 'Local files only. The released 1.3 app cannot load new profiles.')
    return unless confirm('确认型号可公开，保存到本机下载目录？', 'Is this model public? Save to Downloads?')
    dir = Dir.mktmpdir('HeyBuds-', File.join(Dir.home, 'Downloads'))
    File.write(File.join(dir, parts.empty? ? 'Issue.md' : 'PR.md'), draft(model, parts))
    @output.puts t('保存位置', 'Saved in'), dir
    if parts.empty?
      @output.puts t('检查 Issue.md 后可在此反馈', 'Review Issue.md before reporting here'), "#{REPO}/issues/new/choose"
    else
      file = "SystemBattery-#{Digest::SHA256.hexdigest(model.downcase)[0, 12]}.json"
      File.write(File.join(dir, file), JSON.pretty_generate(profile) + "\n")
      @output.puts t("只把 #{file} 放入 fork 的 Sources/HeyBudsProtocol/Resources/。检查 PR.md 后用作 PR 描述。",
                     "Add only #{file} to Sources/HeyBudsProtocol/Resources/ in your fork. Review PR.md and use it as the PR description."),
                   "#{REPO}/blob/main/docs/ADAPT_DEVICE.md" + (@english ? '#english' : '')
    end
  end

  def run
    @output.puts t('HeyBuds · 为自己的设备适配', 'HeyBuds · Add support for your device'),
                 t('只在本机读取 macOS 蓝牙信息。不会发送控制指令或上传数据。输入 q 退出。',
                   'Reads macOS Bluetooth data locally. No device commands or uploads. Enter q to exit.')
    @output.puts t('演示模式 · 不访问蓝牙或保存文件。', 'Demo · No Bluetooth access or files.') if @demo
    catch(:stop) do
      ask('1/4 用出厂蓝牙名连接未适配的耳机或音箱，按回车查找。', '1/4 Connect an unsupported audio device under its factory name. Press Enter to scan.')
      device = select_device
      model = ask('2/4 请按产品资料输入公开的出厂蓝牙名称，不要输入昵称、序列号或地址。',
                  '2/4 Type the public factory Bluetooth name. Never enter nicknames, serial numbers or addresses.')
      unless self.class.public_model?(model) && device.name.casecmp?(model)
        raise Error, t('无法匹配公开型号。请检查出厂名称，移除个人昵称后重试。', 'No safe match. Check the factory name and remove nicknames before retrying.')
      end
      preview(device.levels)
      ask('3/4 请手动断开并重连同一设备。连接稳定后按回车复查，没显示电量也能继续。',
          '3/4 Disconnect and reconnect the same device. Press Enter once connected, even if no battery level appears.')
      matches = scan.select { |d| d.address == device.address || d.name.casecmp?(model) }
      unless matches.one? && matches.first.address == device.address && matches.first.name.casecmp?(model)
        raise Error, t('未找到原设备或记录重复。请连接原设备后重新运行。', 'Original device missing or ambiguous. Reconnect and run again.')
      end
      current = matches.first.levels
      preview(current)
      parts = device.levels.keys & current.keys
      parts = [] if (parts - ['case']).empty?
      if !parts.empty? && !confirm('4/4 请对照 macOS，确认两次电量显示都对应此设备且读数正确。', '4/4 Did both readings match macOS for this device?')
        return
      end
      export(model, parts)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  unless (ARGV - %w[--en --zh --demo]).empty?
    puts 'ruby heybuds-adapt.rb [--en | --zh] [--demo]'
    exit(ARGV == ['--help'] ? 0 : 1)
  end
  $stdin.set_encoding(Encoding::UTF_8)
  $stdout.set_encoding(Encoding::UTF_8)
  begin
    HeyBudsAssistant.new(english: ARGV.include?('--en'), demo: ARGV.include?('--demo')).run
  rescue HeyBudsAssistant::Error => e
    warn e.message
    exit 1
  rescue Interrupt
    exit 130
  rescue SystemCallError
    warn '无法保存，请检查下载目录权限。 / Check access to Downloads.'
    exit 1
  end
end
