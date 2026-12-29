# encoding: ascii-8bit

# Copyright 2022 Ball Aerospace & Technologies Corp.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.

# Modified by OpenC3, Inc.
# All changes Copyright 2026, OpenC3, Inc.
# All Rights Reserved
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

# Provides a demonstration of a Simulated Target

require 'openc3'
require 'stringio'
require 'base64'
require 'openc3/accessors/binary_accessor'
require 'openc3/utilities/crc'

module OpenC3
  # Simulated instrument for the demo. Populates several packets and cycles
  # the telemetry to simulate an active target.
  class SimInst < SimulatedTarget
    SOLAR_PANEL_DFLTS = [-179.0, 179.0, -179.0, 179.0, -95.0] unless defined? SOLAR_PANEL_DFLTS
    HANDSET_BUTTONS = %w(
      BTN_NORTH BTN_WEST BTN_SOUTH BTN_EAST L1 R1 L2_BTN R2_BTN
      START SELECT HAT_UP HAT_DOWN HAT_LEFT HAT_RIGHT L3 R3
    ) unless defined? HANDSET_BUTTONS

    def initialize(target_name)
      super(target_name)

      @target = System.targets[target_name]
      position_filename = File.join(@target.dir, 'data', 'position.bin')
      attitude_filename = File.join(@target.dir, 'data', 'attitude.bin')
      position_data = File.read(position_filename, mode: "rb")
      attitude_data = File.read(attitude_filename, mode: "rb")
      @position_file = StringIO.new(position_data)
      @position_file_size = position_data.length
      @attitude_file = StringIO.new(attitude_data)
      @attitude_file_size = attitude_data.length
      @position_file_bytes_read = 0
      @attitude_file_bytes_read = 0

      @images = []
      data = File.read(File.join(@target.dir, 'public', 'spiral.jpg'), mode: "rb")
      @images << Base64.encode64(data)
      data = File.read(File.join(@target.dir, 'public', 'sun.jpg'), mode: "rb")
      @images << Base64.encode64(data)
      data = File.read(File.join(@target.dir, 'public', 'ganymede.jpg'), mode: "rb")
      @images << Base64.encode64(data)
      @cur_image = 0

      @pos_packet = Structure.new(:BIG_ENDIAN)
      @pos_packet.append_item('DAY', 16, :UINT)
      @pos_packet.append_item('MSOD', 32, :UINT)
      @pos_packet.append_item('USOMS', 16, :UINT)
      @pos_packet.append_item('POSX', 32, :FLOAT)
      @pos_packet.append_item('POSY', 32, :FLOAT)
      @pos_packet.append_item('POSZ', 32, :FLOAT)
      @pos_packet.append_item('SPARE1', 16, :UINT)
      @pos_packet.append_item('SPARE2', 32, :UINT)
      @pos_packet.append_item('SPARE3', 16, :UINT)
      @pos_packet.append_item('VELX', 32, :FLOAT)
      @pos_packet.append_item('VELY', 32, :FLOAT)
      @pos_packet.append_item('VELZ', 32, :FLOAT)
      @pos_packet.append_item('SPARE4', 32, :UINT)
      @pos_packet.enable_method_missing

      @att_packet = Structure.new(:BIG_ENDIAN)
      @att_packet.append_item('DAY', 16, :UINT)
      @att_packet.append_item('MSOD', 32, :UINT)
      @att_packet.append_item('USOMS', 16, :UINT)
      @att_packet.append_item('Q1', 32, :FLOAT)
      @att_packet.append_item('Q2', 32, :FLOAT)
      @att_packet.append_item('Q3', 32, :FLOAT)
      @att_packet.append_item('Q4', 32, :FLOAT)
      @att_packet.append_item('BIASX', 32, :FLOAT)
      @att_packet.append_item('BIASY', 32, :FLOAT)
      @att_packet.append_item('BIASZ', 32, :FLOAT)
      @att_packet.append_item('SPARE', 32, :FLOAT)
      @att_packet.enable_method_missing

      packet = @tlm_packets['HEALTH_STATUS']
      packet.enable_method_missing
      packet.CcsdsSeqFlags = 'NOGROUP'
      packet.CcsdsLength = packet.buffer.length - 7
      packet.temp1 = 50.0
      packet.temp2 = -20.0
      packet.temp3 = 85.0
      packet.temp4 = 0.0
      packet.duration = 10.0
      packet.collect_type = 'NORMAL'

      packet = @tlm_packets['ADCS']
      packet.enable_method_missing
      packet.CcsdsSeqFlags = 'NOGROUP'
      packet.CcsdsLength   = packet.buffer.length - 7

      packet = @tlm_packets['PARAMS']
      packet.enable_method_missing
      packet.CcsdsSeqFlags = 'NOGROUP'
      packet.CcsdsLength = packet.buffer.length - 7
      packet.value1 = 0
      packet.value2 = 0
      packet.value3 = 2
      packet.value4 = 0
      packet.value5 = 0
      packet.write('P_2.2,2', BinaryAccessor::MIN_INT64)
      packet.write('P-3+3=3', BinaryAccessor::MAX_INT64)
      packet.write('P4!@#$%^&*?', 0)
      packet.write('P</5|\>', 1740684371613049856)
      packet.write('P(:6;)', BinaryAccessor::MAX_UINT64)

      packet = @tlm_packets['IMAGE']
      packet.enable_method_missing
      packet.CcsdsSeqFlags = 'NOGROUP'
      packet.CcsdsLength = packet.buffer.length - 7

      packet = @tlm_packets['MECH']
      packet.enable_method_missing
      packet.CcsdsSeqFlags = 'NOGROUP'
      packet.CcsdsLength = packet.buffer.length - 7

      packet = @tlm_packets['HIDDEN']
      packet.enable_method_missing
      packet.CcsdsSeqFlags = 'NOGROUP'
      packet.CcsdsLength = packet.buffer.length - 7

      ['POWER', 'HANDSET', 'NAV', 'MOTION', 'WEATHER', 'PSU', 'LAMP', 'RELAY'].each do |name|
        packet = @tlm_packets[name]
        packet.enable_method_missing
        packet.CcsdsSeqFlags = 'NOGROUP'
        packet.CcsdsLength = packet.buffer.length - 7
      end

      packet = @tlm_packets['MEMDUMP']
      packet.enable_method_missing
      packet.CcsdsSeqFlags = 'NOGROUP'

      @solar_panel_positions = SOLAR_PANEL_DFLTS.dup
      @solar_panel_thread = nil
      @solar_panel_thread_cancel = false

      @track_stars = []
      @track_stars[0] = 1237
      @track_stars[1] = 1329
      @track_stars[2] = 1333
      @track_stars[3] = 1139
      @track_stars[4] = 1161
      @track_stars[5] = 682
      @track_stars[6] = 717
      @track_stars[7] = 814
      @track_stars[8] = 583
      @track_stars[9] = 622

      @bad_temp2 = false
      @last_temp2 = 0
      @quiet = true
      @time_offset = 0
      @ip_address = 0
      @variable_arrays_updated = false
      @memdump_response = nil
      @crc = Crc32.new

      # In volts, amps and ohms. The current limits allow the maximum voltage. Channel 2
      # is off to start with.
      @supply = [
        { on: true, voltage: 12.0, current: 3.0, max_voltage: 20.0, max_current: 3.0, load: 8.0 },
        { on: false, voltage: 5.0, current: 0.5, max_voltage: 8.0, max_current: 1.0, load: 20.0 },
      ]
      @lamp = { lit: 'YES', level: 204, color: [255, 180, 107], kelvin: 2700 }
      @relay_closed = false
      # Packets to send right away because a command changed them
      @changed = []
    end

    def set_rates
      set_rate('ADCS', 10)
      set_rate('HEALTH_STATUS', 100)
      set_rate('PARAMS', 100)
      set_rate('IMAGE', 100)
      set_rate('MECH', 10)
      set_rate('HIDDEN', 500)
      set_rate('JSONTLM', 500)
      set_rate('CBORTLM', 500)
      set_rate('XMLTLM', 500)
      set_rate('HTMLTLM', 500)
      set_rate('HYBRIDTLM', 500)
      set_rate('POWER', 100)
      set_rate('HANDSET', 10)
      set_rate('NAV', 100)
      set_rate('MOTION', 10)
      set_rate('WEATHER', 100)
      set_rate('PSU', 100)
      set_rate('LAMP', 100)
      set_rate('RELAY', 100)
    end

    def tick_period_seconds
      return 0.1 # Override this method to optimize
    end

    def tick_increment
      return 10 # Override this method to optimize
    end

    def write(packet)
      name = packet.packet_name.upcase

      hs_packet = @tlm_packets['HEALTH_STATUS']
      params_packet = @tlm_packets['PARAMS']
      arrays_packet = @tlm_packets['VARIABLE_ARRAYS']
      json_packet = @tlm_packets['JSONTLM']
      cbor_packet = @tlm_packets['CBORTLM']
      xml_packet = @tlm_packets['XMLTLM']
      html_packet = @tlm_packets['HTMLTLM']
      hybrid_packet = @tlm_packets['HYBRIDTLM']

      case name
      when 'COLLECT'
        hs_packet.cmd_acpt_cnt += 1
        hs_packet.collects += 1
        hs_packet.duration = packet.read('duration')
        hs_packet.collect_type = packet.read("type")
      when 'ABORT', 'FLTCMD', 'ARYCMD'
        hs_packet.cmd_acpt_cnt += 1
      when 'CLEAR'
        hs_packet.cmd_acpt_cnt = 0
        hs_packet.collects = 0
      when 'SETPARAMS'
        hs_packet.cmd_acpt_cnt += 1
        params_packet.value1 = packet.read('value1')
        params_packet.value2 = packet.read('value2')
        params_packet.value3 = packet.read('value3')
        params_packet.value4 = packet.read('value4')
        params_packet.value5 = packet.read('value5')
        params_packet.write('P4!@#$%^&*?', packet.read('bigint'))
      when 'ASCIICMD'
        hs_packet.cmd_acpt_cnt += 1
        hs_packet.asciicmd = packet.read('string')
      when 'SLRPNLDEPLOY'
        hs_packet.cmd_acpt_cnt += 1
        return if @solar_panel_thread and @solar_panel_thread.alive?
        @solar_panel_thread = Thread.new do
          @solar_panel_thread_cancel = false
          (0..@solar_panel_positions.size - 1).to_a.reverse_each do |i|
            while (@solar_panel_positions[i] > 0.1) or (@solar_panel_positions[i] < - 0.1)
              if @solar_panel_positions[i] > 3.0
                @solar_panel_positions[i] -= 3.0
              elsif @solar_panel_positions[i] < -3.0
                @solar_panel_positions[i] += 3.0
              else
                @solar_panel_positions[i] = 0.0
              end
              sleep(0.10)
              break if @solar_panel_thread_cancel
            end
            if @solar_panel_thread_cancel
              @solar_panel_thread_cancel = false
              break
            end
          end
        end
      when 'SLRPNLRESET'
        hs_packet.cmd_acpt_cnt += 1
        OpenC3.kill_thread(self, @solar_panel_thread)
        @solar_panel_positions = SOLAR_PANEL_DFLTS.dup
      when 'MEMLOAD', 'BLOCK'
        hs_packet.cmd_acpt_cnt += 1
        hs_packet.blocktest = packet.read('data')
      when 'QUIET'
        hs_packet.cmd_acpt_cnt += 1
        if packet.read('state') == 'TRUE'
          @quiet = true
        else
          @quiet = false
        end
      when 'TIME_OFFSET'
        hs_packet.cmd_acpt_cnt += 1
        @time_offset = packet.read('seconds')
        @ip_address = packet.read('ip_address')
      when 'HIDDEN'
        # Deliberately do not increment cmd_acpt_cnt
        @tlm_packets['HIDDEN'].count = packet.read('count')
      when 'JSONCMD'
        json_packet.buffer = packet.buffer
      when 'CBORCMD'
        cbor_packet.buffer = packet.buffer
      when 'XMLCMD'
        xml_packet.buffer = packet.buffer
      when 'HTMLCMD'
        html_packet.buffer = packet.buffer
      when 'HYBRIDCMD'
        hybrid_packet.buffer = packet.buffer
      when 'VARIABLE_ARRAYS'
        @variable_arrays_updated = true
        # Reset buffer to ensure proper bit_offset recalculation
        arrays_packet.buffer = "\x00" * arrays_packet.defined_length
        # Write only arrays - variable_bit_size will auto-update length fields
        arrays_packet.write('ARRAY1', packet.read('ARRAY1'))
        arrays_packet.write('ARRAY2', packet.read('ARRAY2'))
      when 'MEMDUMP'
        offset = packet.read('OFFSET')
        size = packet.read('SIZE')
        bad_crc = packet.read('BAD_CRC', :RAW)
        # Reject the command if the CRC over OFFSET, SIZE and BAD_CRC doesn't match
        return unless packet.read('CRC') == @crc.calc([offset, size, bad_crc].pack('NNC'))
        # Reject sizes outside the command's range since cmd_raw skips range checks
        return unless packet.get_item('SIZE').range.cover?(size)
        hs_packet.cmd_acpt_cnt += 1
        # Simulated memory is a byte counter where each byte holds its address
        data = Array.new(size) { |i| (offset + i) & 0xFF }.pack('C*')
        crc = @crc.calc(data)
        if bad_crc == 1
          # Flip a random bit after calculating the CRC to simulate downlink corruption
          bit = rand(size * 8)
          data.setbyte(bit / 8, data.getbyte(bit / 8) ^ (0x80 >> (bit % 8)))
        end
        # Commands arrive on a different thread than read so only hand off the
        # values here and let read write them into the MEMDUMP packet
        @memdump_response = [offset, data, crc]
      when 'PSU_OUTPUT', 'PSU_VOLTAGE', 'PSU_CURRENT'
        command_supply(name, packet)
      when 'LAMP_POWER', 'LAMP_LEVEL', 'LAMP_COLOR', 'LAMP_WHITE'
        hs_packet.cmd_acpt_cnt += 1
        command_lamp(name, packet)
      when 'RELAY_SET', 'RELAY_TOGGLE'
        hs_packet.cmd_acpt_cnt += 1
        @relay_closed = name == 'RELAY_TOGGLE' ? !@relay_closed : packet.read('CONTACT') == 'CLOSED'
        @changed << 'RELAY'
      end
    end

    def command_supply(name, packet)
      number = packet.read('CHANNEL')
      # cmd_raw and cmd_no_range_check can send any number
      return unless number.between?(1, @supply.length)

      channel = @supply[number - 1]
      case name
      when 'PSU_OUTPUT'
        channel[:on] = packet.read('STATE') == 'ENABLED'
      when 'PSU_VOLTAGE'
        voltage = packet.read('MILLIVOLTS') / 1000.0
        return if voltage > channel[:max_voltage]

        channel[:voltage] = voltage
      else
        current = packet.read('MILLIAMPS') / 1000.0
        return if current > channel[:max_current]

        channel[:current] = current
      end
      @tlm_packets['HEALTH_STATUS'].cmd_acpt_cnt += 1
      @changed << 'PSU'
    end

    def command_lamp(name, packet)
      case name
      when 'LAMP_POWER'
        @lamp[:lit] = packet.read('LIT')
      when 'LAMP_LEVEL'
        @lamp[:level] = packet.read('LEVEL')
      when 'LAMP_COLOR'
        @lamp[:color] = %w(RED GREEN BLUE).map { |color| packet.read(color) }
        @lamp[:kelvin] = 0
      else
        @lamp[:kelvin] = packet.read('KELVIN')
      end
      @changed << 'LAMP'
    end

    def graceful_kill
      @solar_panel_thread_cancel = true
    end

    def read(count_100hz, time)
      pending_packets = get_pending_packets(count_100hz)
      changed, @changed = @changed, []
      pending_packets |= changed.map { |name| @tlm_packets[name] }

      pending_packets.each do |packet|
        case packet.packet_name
        when 'ADCS'
          # Read 44 Bytes for Position Data
          pos_data = nil
          begin
            pos_data = @position_file.read(44)
            @position_file_bytes_read += 44
          rescue
            # Do Nothing
          end

          if pos_data.nil? or pos_data.length == 0
            # Assume end of file - close and reopen
            @position_file.rewind
            pos_data = @position_file.read(44)
            @position_file_bytes_read = 44
          end

          @pos_packet.buffer = pos_data
          packet.posx = @pos_packet.posx
          packet.posy = @pos_packet.posy
          packet.posz = @pos_packet.posz
          packet.velx = @pos_packet.velx
          packet.vely = @pos_packet.vely
          packet.velz = @pos_packet.velz

          # Read 40 Bytes for Attitude Data
          att_data = nil
          begin
            att_data = @attitude_file.read(40)
            @attitude_file_bytes_read += 40
          rescue
            # Do Nothing
          end

          if att_data.nil? or att_data.length == 0
            @attitude_file.rewind
            att_data = @attitude_file.read(40)
            @attitude_file_bytes_read = 40
          end

          @att_packet.buffer = att_data
          packet.q1 = @att_packet.q1
          packet.q2 = @att_packet.q2
          packet.q3 = @att_packet.q3
          packet.q4 = @att_packet.q4
          packet.biasx = @att_packet.biasx
          packet.biasy = @att_packet.biasy
          packet.biasy = @att_packet.biasz

          packet.star1id = @track_stars[((count_100hz / 100) + 0) % 10]
          packet.star2id = @track_stars[((count_100hz / 100) + 1) % 10]
          packet.star3id = @track_stars[((count_100hz / 100) + 2) % 10]
          packet.star4id = @track_stars[((count_100hz / 100) + 3) % 10]
          packet.star5id = @track_stars[((count_100hz / 100) + 4) % 10]

          packet.posprogress = (@position_file_bytes_read.to_f / @position_file_size.to_f) * 100.0
          packet.attprogress = (@attitude_file_bytes_read.to_f / @attitude_file_size.to_f) * 100.0

          packet.timesec = time.tv_sec - @time_offset
          packet.timeus  = time.tv_usec
          packet.ccsdsseqcnt += 1

        when 'HEALTH_STATUS'
          if @quiet
            @bad_temp2 = false
            cycle_tlm_item(packet, 'temp1', -15.0, 15.0, 5.0)
            cycle_tlm_item(packet, 'temp2', -50.0, 25.0, -1.0)
            cycle_tlm_item(packet, 'temp3', 0.0, 50.0, 2.0)
            cycle_tlm_item(packet, 'temp4', 0.0, 20.0, -0.1)
            cycle_tlm_item(packet, 'bracket[0]', 0, 100, 10)
          else
            cycle_tlm_item(packet, 'temp1', -95.0, 95.0, 5.0)
            if @bad_temp2
              packet.write('temp2', @last_temp2)
              @bad_temp2 = false
            end
            @last_temp2 = cycle_tlm_item(packet, 'temp2', -50.0, 50.0, -1.0)
            if (packet.temp2.abs - 30).abs < 2
              packet.write('temp2', Float::NAN)
              @bad_temp2 = true
            elsif (packet.temp2.abs - 20).abs < 2
              packet.write('temp2', -Float::INFINITY)
              @bad_temp2 = true
            elsif (packet.temp2.abs - 10).abs < 2
              packet.write('temp2', Float::INFINITY)
              @bad_temp2 = true
            end
            cycle_tlm_item(packet, 'temp3', -30.0, 80.0, 2.0)
            cycle_tlm_item(packet, 'temp4', 0.0, 20.0, -0.1)
            cycle_tlm_item(packet, 'bracket[0]', 0, 255, 10)
          end

          packet.timesec = time.tv_sec - @time_offset
          packet.timeus  = time.tv_usec
          packet.ccsdsseqcnt += 1

          ary = []
          10.times do |index|
            ary << index
          end
          packet.ary = ary

          if @quiet
            packet.ground1status = 'CONNECTED'
            packet.ground2status = 'CONNECTED'
          else
            if count_100hz % 1000 == 0
              if packet.ground1status == 'CONNECTED'
                packet.ground1status = 'UNAVAILABLE'
              else
                packet.ground1status = 'CONNECTED'
              end
            end

            if count_100hz % 500 == 0
              if packet.ground2status == 'CONNECTED'
                packet.ground2status = 'UNAVAILABLE'
              else
                packet.ground2status = 'CONNECTED'
              end
            end
          end

        when 'PARAMS'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          packet.ip_address = @ip_address

          if @quiet
            packet.value2 = 0
            packet.value4 = 0
          else
            packet.value2 = 1
            packet.value4 = 1
          end

        when 'IMAGE'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          if packet.ccsdsseqcnt % 20 == 0
            @cur_image += 1
            @cur_image = 0 if @cur_image == @images.length
          end
          packet.image = @images[@cur_image]
          # Create an Array and then initialize
          # using a sample of all possible hex values (0..15)
          # finally pack it into binary using the Character 'C' specifier
          packet.block = Array.new(1000) { Array(0..15).sample }.pack("C*")

        when 'MECH'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          packet.slrpnl1 = @solar_panel_positions[0]
          packet.slrpnl2 = @solar_panel_positions[1]
          packet.slrpnl3 = @solar_panel_positions[2]
          packet.slrpnl4 = @solar_panel_positions[3]
          packet.slrpnl5 = @solar_panel_positions[4]
          packet.current = 0.5
          packet.strings = ['STRING1'.ljust(256, "\x00"), 'STRING2'.ljust(256, "\x00"), 'STRING3'.ljust(256, "\x00")]
          packet.CcsdsLength = packet.buffer.length - 7

        when 'HIDDEN'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1

        when 'POWER'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          # Discharges for two minutes and then charges for one
          seconds = (count_100hz / 100) % 180
          charging = seconds >= 120
          used = charging ? (180 - seconds) / 60.0 : seconds / 120.0
          # Low enough for its limits, unless quiet
          lowest = @quiet ? 40.0 : 15.0
          charge = 100.0 - ((100.0 - lowest) * used)
          packet.batt_charge = charge
          packet.batt_voltage = (10500 + (charge * 21)).round
          packet.batt_current = charging ? -2500 : 1250
          packet.charger = charging ? 'CONNECTED' : 'DISCONNECTED'

        when 'HANDSET'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          angle = count_100hz / 100.0
          packet.lx = (127.5 + (127.5 * Math.cos(angle))).round
          packet.ly = (127.5 - (127.5 * Math.sin(angle))).round
          packet.rx = (127.5 + (127.5 * Math.sin(angle / 2))).round
          packet.ry = (127.5 - (127.5 * Math.sin(angle / 3))).round
          # One button at a time, with a trigger's travel while it's pressed
          pressed = HANDSET_BUTTONS[(count_100hz / 100) % HANDSET_BUTTONS.length]
          HANDSET_BUTTONS.each { |button| packet.write(button, button == pressed ? 1 : 0) }
          packet.l2 = pressed == 'L2_BTN' ? 200 : 0
          packet.r2 = pressed == 'R2_BTN' ? 200 : 0

        when 'NAV'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          # A circular orbit every 90 minutes over the turning Earth
          seconds = time.to_f
          angle = (seconds % 5400) / 5400 * 2 * Math::PI
          inclination = 51.6 * Math::PI / 180
          latitude = Math.asin(Math.sin(inclination) * Math.sin(angle))
          longitude = Math.atan2(Math.cos(inclination) * Math.sin(angle), Math.cos(angle))
          longitude = (((longitude * 180 / Math::PI) - (seconds % 86400 / 240) + 180) % 360) - 180
          heading = Math.atan2(Math.cos(inclination), Math.sin(inclination) * Math.cos(angle))
          packet.lat = (latitude * 180 / Math::PI * 1e7).round
          packet.lon = (longitude * 1e7).round
          packet.alt = 420000.0 + (5000 * Math.sin(angle))
          packet.vel = 7660.0
          packet.heading = (heading * 180 / Math::PI * 100).round
          # Loses its position for ten seconds every three minutes
          locked = (count_100hz / 100) % 180 < 170
          packet.receiver = locked ? 'LOCKED' : 'SEARCHING'
          packet.sats = locked ? 11 : 2

        when 'MOTION'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          # Rocks slowly, so gravity moves between the axes
          seconds = count_100hz / 100.0
          roll = 30 * Math.sin(seconds / 3) * Math::PI / 180
          pitch = 20 * Math.sin(seconds / 2) * Math::PI / 180
          packet.rate_x = (1000 * Math.cos(seconds / 3)).round
          packet.rate_y = (1000 * Math.cos(seconds / 2)).round
          packet.rate_z = (200 * Math.sin(seconds / 5)).round
          packet.acc_x = (-1000 * Math.sin(pitch)).round
          packet.acc_y = (1000 * Math.sin(roll) * Math.cos(pitch)).round
          packet.acc_z = (1000 * Math.cos(roll) * Math.cos(pitch)).round
          packet.field_x = (200 * Math.cos(seconds / 20)).round
          packet.field_y = (200 * Math.sin(seconds / 20)).round
          packet.field_z = -450

        when 'WEATHER'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          angle = count_100hz / 100.0 / 60
          packet.air_temp = 21.0 + (4 * Math.sin(angle))
          packet.air_humidity = 48.0 - (12 * Math.sin(angle))

        when 'PSU'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          @supply.each.with_index(1) do |channel, number|
            # Above the current limit, the voltage drops until the load only takes that much
            current = channel[:on] ? [channel[:voltage] / channel[:load], channel[:current]].min : 0.0
            voltage = current * channel[:load]
            packet.write("OUT_#{number}", channel[:on] ? 'ENABLED' : 'DISABLED')
            packet.write("VSET_#{number}", (channel[:voltage] * 1000).round)
            packet.write("ISET_#{number}", (channel[:current] * 1000).round)
            packet.write("VOUT_#{number}", (voltage * 1000).round)
            packet.write("IOUT_#{number}", (current * 1000).round)
            packet.write("POUT_#{number}", (voltage * current * 1000).round)
            limited = channel[:voltage] / channel[:load] > channel[:current]
            regulation = limited ? 'CURRENT' : 'VOLTAGE'
            packet.write("REG_#{number}", channel[:on] ? regulation : 'NOTHING')
          end

        when 'LAMP'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          packet.lit = @lamp[:lit]
          packet.level = @lamp[:level]
          packet.red, packet.green, packet.blue = @lamp[:color]
          packet.kelvin = @lamp[:kelvin]

        when 'RELAY'
          packet.timesec = time.tv_sec - @time_offset
          packet.timeus = time.tv_usec
          packet.ccsdsseqcnt += 1
          packet.contact = @relay_closed ? 'CLOSED' : 'OPEN'
        end
      end

      unless @quiet
        # Every 10s throw an unknown packet at the server just to demo that
        data = Array.new(10) { rand(0..255) }.pack("C*")
        if count_100hz % 1000 == 900
          pending_packets << Packet.new(nil, nil, :BIG_ENDIAN, nil, data)
        end
      end

      if @variable_arrays_updated
        @variable_arrays_updated = false
        arrays_packet = @tlm_packets['VARIABLE_ARRAYS']
        arrays_packet.write('TIMESEC', time.tv_sec - @time_offset)
        arrays_packet.write('TIMEUS', time.tv_usec)
        arrays_packet.write('CCSDSSEQCNT', arrays_packet.read('CCSDSSEQCNT') + 1)
        pending_packets << arrays_packet
      end

      memdump_response, @memdump_response = @memdump_response, nil
      if memdump_response
        offset, data, crc = memdump_response
        memdump_packet = @tlm_packets['MEMDUMP']
        memdump_packet.write('OFFSET', offset)
        # Writing DATA resizes the packet and updates SIZE due to VARIABLE_BIT_SIZE
        memdump_packet.write('DATA', data)
        memdump_packet.write('CRC', crc)
        memdump_packet.write('CCSDSLENGTH', memdump_packet.buffer(false).length - 7)
        memdump_packet.write('TIMESEC', time.tv_sec - @time_offset)
        memdump_packet.write('TIMEUS', time.tv_usec)
        memdump_packet.write('CCSDSSEQCNT', memdump_packet.read('CCSDSSEQCNT') + 1)
        pending_packets << memdump_packet
      end

      pending_packets
    end
  end
end
