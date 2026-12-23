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

require 'spec_helper'
require 'openc3/logs/packet_log_writer'
require 'openc3/logs/packet_log_reader'
require 'openc3/models/target_model'
require 'openc3/utilities/aws_bucket'
require 'fileutils'
require 'zlib'

module OpenC3
  describe PacketLogWriter do
    before(:all) do
      setup_system()
      @log_dir = File.expand_path(File.join(SPEC_DIR, 'install', 'outputs', 'logs'))
      FileUtils.mkdir_p(@log_dir)
    end

    before(:each) do
      @files = {}
      s3 = double("AwsS3Client").as_null_object
      allow(Aws::S3::Client).to receive(:new).and_return(s3)
      allow(s3).to receive(:put_object) do |args|
        @files[File.basename(args[:key])] = args[:body].read
      end
    end

    describe "initialize" do
      it "raises with a cycle_time < #{PacketLogWriter::CYCLE_TIME_INTERVAL}" do
        expect { PacketLogWriter.new(@log_dir, "test", true, 0, nil) }.to raise_error("cycle_time must be >= #{PacketLogWriter::CYCLE_TIME_INTERVAL}")
        expect { PacketLogWriter.new(@log_dir, "test", true, 1, nil) }.to raise_error("cycle_time must be >= #{PacketLogWriter::CYCLE_TIME_INTERVAL}")
        expect { PacketLogWriter.new(@log_dir, "test", true, 1.5, nil) }.to raise_error("cycle_time must be >= #{PacketLogWriter::CYCLE_TIME_INTERVAL}")
      end
    end

    describe "write" do
      it "raises with invalid type" do
        capture_io do |stdout|
          plw = PacketLogWriter.new(@log_dir, 'test')
          plw.write(:BLAH, :CMD, 'TGT', 'CMD', 0, true, "\x01\x02", nil, '0-0')
          expect(stdout.string).to match("Unknown entry_type: BLAH")
          threads = plw.shutdown
          threads.each { |t| t.join }
        end
      end

      it "logs an out of order error for live packets with decreasing time" do
        capture_io do |stdout|
          now = Time.now.to_nsec_from_epoch
          plw = PacketLogWriter.new(@log_dir, 'test')
          # Live packet at the current time then a live packet one second in the past
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now, false, "\x01\x02", nil, '0-0')
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now - 1_000_000_000, false, "\x03\x04", nil, '0-0')
          expect(stdout.string).to match("out of order time detected")
          threads = plw.shutdown
          threads.each { |t| t.join }
        end
      end

      it "does not log an out of order error for stored packets in the past" do
        capture_io do |stdout|
          now = Time.now.to_nsec_from_epoch
          plw = PacketLogWriter.new(@log_dir, 'test')
          # Live packet at the current time establishes the previous time
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now, false, "\x01\x02", nil, '0-0')
          # Stored (historical) packet way in the past must not trigger the check
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', 1_000_000_000, true, "\x03\x04", nil, '0-0')
          # A subsequent live packet at the current time must also not trigger the check
          # because the stored packet did not update the previous time
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now + 1_000_000_000, false, "\x05\x06", nil, '0-0')
          expect(stdout.string).to_not match("out of order time detected")
          threads = plw.shutdown
          threads.each { |t| t.join }
        end
      end

      it "keeps the same file when stored good times move backward" do
        capture_io do |stdout|
          now = Time.now.to_nsec_from_epoch
          plw = PacketLogWriter.new(@log_dir, 'test')
          # Stored packet at the current time establishes the previous time
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now, true, "\x01\x02", nil, '0-0')
          # A stored packet with a valid but earlier time is normal and must neither
          # start a new file nor log an out of order error
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now - 1_000_000_000, true, "\x03\x04", nil, '0-0')
          expect(stdout.string).to_not match("out of order time detected")
          threads = plw.shutdown
          threads.each { |t| t.join }
          # One file, named with the earliest and latest packet times
          first = Time.from_nsec_from_epoch(now - 1_000_000_000).to_timestamp
          last = Time.from_nsec_from_epoch(now).to_timestamp
          expect(@files.keys).to contain_exactly("#{first}__#{last}__test.bin.gz")
        end
      end

      it "segregates invalid (pre clock sync) stored times into their own file" do
        capture_io do |stdout|
          now = Time.now.to_nsec_from_epoch
          plw = PacketLogWriter.new(@log_dir, 'test')
          # Valid stored packet at the current time opens a normally named file
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now, true, "\x01\x02", nil, '0-0')
          # Stored packet with a 1970 time (before clock/GPS sync) rolls into its own file
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', 1_000_000_000, true, "\x03\x04", nil, '0-0')
          # The first valid packet after the 1970s rolls a fresh, properly named file
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now + 1_000_000_000, true, "\x05\x06", nil, '0-0')
          expect(stdout.string).to_not match("out of order time detected")
          expect(stdout.string).to match("segregating invalid packet time")
          threads = plw.shutdown
          threads.each { |t| t.join }
          # Three files: valid, invalid (1970), valid
          expect(@files.keys.length).to eq 3
          # Exactly one file is named with the invalid (pre clock sync) time; rest are current
          years = @files.keys.map { |name| name[0..3].to_i }
          expect(years.count { |y| y < 2000 }).to eq 1
          expect(years.count { |y| y >= 2000 }).to eq 2
        end
      end

      it "segregates invalid (pre clock sync) realtime times into their own file" do
        capture_io do |stdout|
          now = Time.now.to_nsec_from_epoch
          plw = PacketLogWriter.new(@log_dir, 'test')
          # Realtime packets before the clock/GPS synced report a 1970 time
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', 1_000_000_000, false, "\x01\x02", nil, '0-0')
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', 2_000_000_000, false, "\x03\x04", nil, '0-0')
          # First valid time after the clock syncs rolls a fresh, properly named file
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now, false, "\x05\x06", nil, '0-0')
          expect(stdout.string).to_not match("out of order time detected")
          expect(stdout.string).to match("segregating invalid packet time")
          threads = plw.shutdown
          threads.each { |t| t.join }
          # Two files: invalid (1970) then valid - the valid file is not tainted with 1970
          expect(@files.keys.length).to eq 2
          years = @files.keys.map { |name| name[0..3].to_i }
          expect(years.count { |y| y < 2000 }).to eq 1
          expect(years.count { |y| y >= 2000 }).to eq 1
        end
      end

      it "does not log an out of order error when historical stored telemetry precedes live telemetry" do
        # Reproduces issue #3540: injecting historical telemetry with stored=true and a
        # past received_time then receiving live telemetry logged an out of order error.
        capture_io do |stdout|
          now = Time.now.to_nsec_from_epoch
          past = 2_794_000_000_000 # ~1970-01-01 00:46:34, the time from the issue report
          plw = PacketLogWriter.new(@log_dir, 'test')
          # Historical telemetry injected with stored=true and a past time / received_time
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', past, true, "\x01\x02", nil, '0-0', received_time_nsec_since_epoch: past)
          # Live telemetry with a modern time / received_time must not trigger the check
          plw.write(:RAW_PACKET, :TLM, 'TGT', 'PKT', now, false, "\x03\x04", nil, '0-0', received_time_nsec_since_epoch: now)
          expect(stdout.string).to_not match("out of order time detected")
          threads = plw.shutdown
          threads.each { |t| t.join }
          # The historical (1970) packet is segregated from the live packet: two files,
          # one named with the pre-2000 time, so the live file's name is not tainted
          expect(@files.keys.length).to eq 2
          years = @files.keys.map { |name| name[0..3].to_i }
          expect(years.count { |y| y < 2000 }).to eq 1
          expect(years.count { |y| y >= 2000 }).to eq 1
        end
      end

      it "writes binary data to a binary file" do
        first_time = Time.now.to_nsec_from_epoch
        last_time = first_time += 1_000_000_000
        first_timestamp = Time.from_nsec_from_epoch(first_time).to_timestamp
        last_timestamp = Time.from_nsec_from_epoch(last_time).to_timestamp
        label = 'test'
        plw = PacketLogWriter.new(@log_dir, label)
        expect(plw.instance_variable_get(:@file_size)).to eq 0
        # Mark the first packet as "stored" (true)
        plw.write(:RAW_PACKET, :TLM, 'TGT1', 'PKT1', first_time, true, "\x01\x02", nil, '0-0')
        expect(plw.instance_variable_get(:@file_size)).to_not eq 0
        plw.write(:RAW_PACKET, :TLM, 'TGT2', 'PKT2', last_time, false, "\x03\x04", nil, '0-0')
        threads = plw.shutdown
        threads.each { |t| t.join }

        # Files copied to S3 are named via the first_time, last_time, label
        expect(@files.keys).to contain_exactly("#{first_timestamp}__#{last_timestamp}__#{label}.bin.gz")

        # Verify the OPENC3 header on the binary file
        bin = @files["#{first_timestamp}__#{last_timestamp}__#{label}.bin.gz"]
        io = StringIO.new(bin)
        gz = Zlib::GzipReader.new(io)
        bin = gz.read
        results = bin.unpack("Z8")[0]
        expect(results).to eq 'COSMOS5_'
        # puts bin.formatted

        # Verify the packets by using PacketLogReader
        File.open('test_log.bin', 'wb') { |file| file.write bin }
        reader = PacketLogReader.new
        reader.open('test_log.bin')
        pkt = reader.read
        expect(pkt.target_name).to eq 'TGT1'
        expect(pkt.packet_name).to eq 'PKT1'
        expect(pkt.stored).to be true
        expect(pkt.buffer).to eq "\x01\x02"
        pkt = reader.read
        expect(pkt.target_name).to eq 'TGT2'
        expect(pkt.packet_name).to eq 'PKT2'
        expect(pkt.stored).to be false
        expect(pkt.buffer).to eq "\x03\x04"
        pkt = reader.read
        expect(pkt).to be_nil
        reader.close()
        FileUtils.rm_f 'test_log.bin'
      end

      # Writes the given packets, then returns what PacketLogReader reads back
      def write_and_read(packets, data_format: :CBOR)
        plw = PacketLogWriter.new(@log_dir, 'test')
        plw.data_format = data_format
        now = Time.now.to_nsec_from_epoch
        packets.each do |type, target_name, packet_name, data|
          plw.write(type, :TLM, target_name, packet_name, now, false, data, nil, '0-0')
        end
        threads = plw.shutdown
        threads.each { |t| t.join }
        expect(@files.keys.length).to eq 1
        bin = Zlib::GzipReader.new(StringIO.new(@files.values.first)).read
        File.open('test_log.bin', 'wb') { |file| file.write bin }
        reader = PacketLogReader.new
        reader.open('test_log.bin')
        got = []
        while (pkt = reader.read(false))
          got << pkt
        end
        reader.close()
        got
      ensure
        FileUtils.rm_f 'test_log.bin'
      end

      it "frames a packet buffer tagged UTF-8 by its bytes" do
        # redis-client returns a buffer tagged UTF-8 whenever its bytes happen to be
        # valid UTF-8. These 20 bytes are a demo HIDDEN packet from a corrupt log:
        # its two multibyte sequences (d5 96, cb b5) made the entry length 2 short,
        # so the reader lost its place and the rest of the file was unreadable.
        buffer = ['000dd5966b1c45230002cbb50001000000000000'].pack('H*').force_encoding('UTF-8')
        expect(buffer.valid_encoding?).to be true
        expect(buffer.length).to eq 18
        expect(buffer.bytesize).to eq 20

        got = write_and_read([[:RAW_PACKET, 'INST', 'HIDDEN', buffer], [:RAW_PACKET, 'INST', 'ADCS', "\x01\x02"]])
        expect(got.map { |pkt| [pkt.packet_name, pkt.buffer] }).to eql [['HIDDEN', buffer.b], ['ADCS', "\x01\x02".b]]
        # The caller's buffer isn't changed to binary
        expect(buffer.encoding).to eq Encoding::UTF_8
      end

      # This file is ascii-8bit, so build non-ASCII names as the UTF-8 strings they are at runtime
      def utf8(string)
        string.dup.force_encoding('UTF-8')
      end

      it "frames non-ASCII target and packet names by their bytes" do
        target_name = utf8('TÉST')
        packet_name = utf8('PKTÜ')
        expect(target_name.bytesize).to eq target_name.length + 1

        got = write_and_read([[:RAW_PACKET, target_name, packet_name, "\x01\x02"], [:RAW_PACKET, 'TGT', 'PKT', "\x03\x04"]])
        # The reader returns names as binary strings, so compare bytes
        expect(got.map { |pkt| [pkt.target_name.b, pkt.packet_name.b, pkt.buffer] }).to eql [
          [target_name.b, packet_name.b, "\x01\x02".b], ['TGT', 'PKT', "\x03\x04".b]
        ]
      end

      it "frames a JSON key map with non-ASCII item names by its bytes" do
        # The JSON key map is UTF-8 text, so non-ASCII item names are multibyte
        item_name = utf8('TÉMP')
        got = write_and_read([[:JSON_PACKET, 'TGT', 'JSON', { item_name => 1.5 }], [:RAW_PACKET, 'TGT', 'PKT', "\x03\x04"]], data_format: :JSON)
        expect(got.length).to eq 2
        expect(got[0].read(item_name)).to eq 1.5
        expect([got[1].packet_name, got[1].buffer]).to eql ['PKT', "\x03\x04".b]
      end

      it "round trips non-ASCII extra" do
        # JSON.generate returns UTF-8. Appending that to the binary log entry raises
        # Encoding::CompatibilityError once the entry holds a byte >= 0x80 (the packet
        # time nearly always does), which silently dropped the packet from the log.
        # The extra length field also has to count bytes rather than characters.
        now = Time.now.to_nsec_from_epoch
        extra = { 'note' => 'café', 'flow_uuid' => '1234-5678' }
        encoded = JSON.generate(extra.as_json, allow_nan: true)
        expect(encoded.bytesize).to_not eq encoded.length

        plw = PacketLogWriter.new(@log_dir, 'test')
        # JSON format so extra goes through JSON.generate. to_cbor already returns a
        # binary string where length == bytesize.
        plw.data_format = :JSON
        plw.write(:RAW_PACKET, :CMD, 'TGT1', 'PKT1', now, false, "\x01\x02", nil, '0-0', extra: extra)
        plw.write(:RAW_PACKET, :CMD, 'TGT2', 'PKT2', now, false, "\x03\x04", nil, '0-0')
        threads = plw.shutdown
        threads.each { |t| t.join }

        expect(@files.keys.length).to eq 1
        bin = Zlib::GzipReader.new(StringIO.new(@files.values.first)).read
        File.open('test_log.bin', 'wb') { |file| file.write bin }
        reader = PacketLogReader.new
        reader.open('test_log.bin')
        got = []
        while (pkt = reader.read)
          got << [pkt.target_name, pkt.buffer]
        end
        # The packet carrying extra must be present, and the one after it must still
        # be readable, which only happens if the entry length counted bytes
        expect(got).to eql [['TGT1', "\x01\x02"], ['TGT2', "\x03\x04"]]
        reader.close()
        FileUtils.rm_f 'test_log.bin'
      end
      
      %i[CBOR JSON].each do |data_format|
        it "round trips RAW_PACKET extra using #{data_format}" do
          time = Time.now.to_nsec_from_epoch
          timestamp = Time.from_nsec_from_epoch(time).to_timestamp
          label = 'extra'
          plw = PacketLogWriter.new(@log_dir, label)
          plw.data_format = data_format
          extra = { 'username' => 'test', 'count' => 5 }
          plw.write(:RAW_PACKET, :TLM, 'TGT1', 'PKT1', time, false, "\x01\x02", nil, '0-0', extra: extra)
          # A second packet without extra to prove a stale extra isn't carried over
          plw.write(:RAW_PACKET, :TLM, 'TGT1', 'PKT1', time, false, "\x03\x04", nil, '0-0')
          threads = plw.shutdown
          threads.each { |t| t.join }

          bin = @files["#{timestamp}__#{timestamp}__#{label}.bin.gz"]
          gz = Zlib::GzipReader.new(StringIO.new(bin))
          File.open('test_log.bin', 'wb') { |file| file.write gz.read }
          reader = PacketLogReader.new
          reader.open('test_log.bin')
          # The extra must decode without raising regardless of data_format,
          # which requires the writer to flag CBOR encoded extra
          pkt = reader.read
          expect(pkt.target_name).to eq 'TGT1'
          expect(pkt.packet_name).to eq 'PKT1'
          expect(pkt.buffer).to eq "\x01\x02"
          expect(pkt.extra).to eq extra
          pkt = reader.read
          expect(pkt.buffer).to eq "\x03\x04"
          expect(pkt.extra).to be_nil
          reader.close()
          FileUtils.rm_f 'test_log.bin'
        end

        it "clears a stale RAW_PACKET extra on a defined packet using #{data_format}" do
          time = Time.now.to_nsec_from_epoch
          timestamp = Time.from_nsec_from_epoch(time).to_timestamp
          label = 'stale'
          # INST HEALTH_STATUS is defined, so the reader identifies and defines
          # it and hands back the shared System packet on every read
          buffer = System.telemetry.packet('INST', 'HEALTH_STATUS').buffer
          plw = PacketLogWriter.new(@log_dir, label)
          plw.data_format = data_format
          extra = { 'username' => 'test' }
          plw.write(:RAW_PACKET, :TLM, 'INST', 'HEALTH_STATUS', time, false, buffer, nil, '0-0', extra: extra)
          plw.write(:RAW_PACKET, :TLM, 'INST', 'HEALTH_STATUS', time, false, buffer, nil, '0-0')
          threads = plw.shutdown
          threads.each { |t| t.join }

          bin = @files["#{timestamp}__#{timestamp}__#{label}.bin.gz"]
          gz = Zlib::GzipReader.new(StringIO.new(bin))
          File.open('test_log.bin', 'wb') { |file| file.write gz.read }
          reader = PacketLogReader.new
          reader.open('test_log.bin')
          pkt = reader.read
          expect(pkt.extra).to eq extra
          pkt = reader.read
          expect(pkt.extra).to be_nil
          reader.close()
          FileUtils.rm_f 'test_log.bin'
        end
      end

      it "reads a pre-7.3.1 RAW_PACKET extra written as CBOR without the CBOR flag" do
        time = Time.now.to_nsec_from_epoch
        timestamp = Time.from_nsec_from_epoch(time).to_timestamp
        label = 'legacy'
        extra = { 'username' => 'test', 'count' => 5 }
        plw = PacketLogWriter.new(@log_dir, label)
        plw.write(:RAW_PACKET, :TLM, 'TGT1', 'PKT1', time, false, "\x01\x02", nil, '0-0', extra: extra)
        threads = plw.shutdown
        threads.each { |t| t.join }

        bin = @files["#{timestamp}__#{timestamp}__#{label}.bin.gz"]
        gz = Zlib::GzipReader.new(StringIO.new(bin))
        bin = gz.read
        # Turn the file into what the pre-7.3.1 writer produced by clearing
        # PacketLogConstants::OPENC3_CBOR_FLAG_MASK on the RAW_PACKET entries, leaving the extra
        # CBOR encoded while the flag claims JSON
        offset = PacketLogConstants::OPENC3_HEADER_LENGTH
        cleared = 0
        while offset < bin.length
          length = bin[offset, 4].unpack1('N')
          flags = bin[(offset + 4), 2].unpack1('n')
          if flags & PacketLogConstants::OPENC3_ENTRY_TYPE_MASK == PacketLogConstants::OPENC3_RAW_PACKET_ENTRY_TYPE_MASK
            expect(flags & PacketLogConstants::OPENC3_CBOR_FLAG_MASK).to eq PacketLogConstants::OPENC3_CBOR_FLAG_MASK
            bin[(offset + 4), 2] = [flags & ~PacketLogConstants::OPENC3_CBOR_FLAG_MASK].pack('n')
            cleared += 1
          end
          offset += 4 + length
        end
        expect(cleared).to eq 1

        File.open('test_log.bin', 'wb') { |file| file.write bin }
        reader = PacketLogReader.new
        reader.open('test_log.bin')
        pkt = reader.read
        expect(pkt.buffer).to eq "\x01\x02"
        expect(pkt.extra).to eq extra
        reader.close()
        FileUtils.rm_f 'test_log.bin'
      end

      it "raises the JSON error when a JSON flagged extra is neither JSON nor CBOR" do
        reader = PacketLogReader.new
        garbage = "\xff\xfe\xfd"
        entry = "\x00" * 12 + [garbage.length].pack('N') + garbage
        expect {
          reader.send(:handle_received_time_extra_and_data, entry, 0, false, true, false)
        }.to raise_error(JSON::ParserError)
      end

      it "correctly writes multiple files in a row" do
        first_time = Time.now.to_nsec_from_epoch
        last_time = first_time += 1_000_000_000
        first_time2 = first_time + 1
        last_time2 = last_time + 1
        first_timestamp = Time.from_nsec_from_epoch(first_time).to_timestamp
        last_timestamp = Time.from_nsec_from_epoch(last_time).to_timestamp
        first_timestamp2 = Time.from_nsec_from_epoch(first_time2).to_timestamp
        last_timestamp2 = Time.from_nsec_from_epoch(last_time2).to_timestamp
        label = 'test'
        plw = PacketLogWriter.new(@log_dir, label)
        expect(plw.instance_variable_get(:@file_size)).to eq 0
        # Mark the first packet as "stored" (true)
        plw.write(:RAW_PACKET, :TLM, 'TGT1', 'PKT1', first_time, true, "\x01\x02", nil, '0-0')
        expect(plw.instance_variable_get(:@file_size)).to_not eq 0
        plw.write(:RAW_PACKET, :TLM, 'TGT2', 'PKT2', last_time, false, "\x03\x04", nil, '0-0')
        plw.start_new_file
        expect(plw.instance_variable_get(:@file_size)).to eq PacketLogWriter::OPENC3_FILE_HEADER.length
        plw.write(:RAW_PACKET, :TLM, 'TGT2', 'PKT2', first_time2, false, "\x03\x04", nil, '0-0')
        expect(plw.instance_variable_get(:@file_size)).to_not eq 0
        plw.write(:RAW_PACKET, :TLM, 'TGT1', 'PKT1', last_time2, true, "\x01\x02", nil, '0-0')
        threads = plw.shutdown
        threads.each { |t| t.join }

        # Files copied to S3 are named via the first_time, last_time, label
        expect(@files.keys).to contain_exactly(
          "#{first_timestamp}__#{last_timestamp}__#{label}.bin.gz",
          "#{first_timestamp2}__#{last_timestamp2}__#{label}.bin.gz"
        )

        # Verify the OPENC3 header on the binary file
        bin = @files["#{first_timestamp}__#{last_timestamp}__#{label}.bin.gz"]
        io = StringIO.new(bin)
        gz = Zlib::GzipReader.new(io)
        bin = gz.read
        results = bin.unpack("Z8")[0]
        expect(results).to eq 'COSMOS5_'
        # puts bin.formatted

        # Verify the OPENC3 header on the binary file
        bin2 = @files["#{first_timestamp2}__#{last_timestamp2}__#{label}.bin.gz"]
        io2 = StringIO.new(bin2)
        gz2 = Zlib::GzipReader.new(io2)
        bin2 = gz2.read
        results = bin2.unpack("Z8")[0]
        expect(results).to eq 'COSMOS5_'
        # puts bin.formatted

        # Verify the packets by using PacketLogReader
        File.open('test_log.bin', 'wb') { |file| file.write bin }
        reader = PacketLogReader.new
        reader.open('test_log.bin')
        pkt = reader.read
        expect(pkt.target_name).to eq 'TGT1'
        expect(pkt.packet_name).to eq 'PKT1'
        expect(pkt.stored).to be true
        expect(pkt.buffer).to eq "\x01\x02"
        pkt = reader.read
        expect(pkt.target_name).to eq 'TGT2'
        expect(pkt.packet_name).to eq 'PKT2'
        expect(pkt.stored).to be false
        expect(pkt.buffer).to eq "\x03\x04"
        pkt = reader.read
        expect(pkt).to be_nil
        reader.close()
        FileUtils.rm_f 'test_log.bin'

        File.open('test_log.bin', 'wb') { |file| file.write bin2 }
        reader = PacketLogReader.new
        reader.open('test_log.bin')
        pkt = reader.read
        expect(pkt.target_name).to eq 'TGT2'
        expect(pkt.packet_name).to eq 'PKT2'
        expect(pkt.stored).to be false
        expect(pkt.buffer).to eq "\x03\x04"
        pkt = reader.read
        expect(pkt.target_name).to eq 'TGT1'
        expect(pkt.packet_name).to eq 'PKT1'
        expect(pkt.stored).to be true
        expect(pkt.buffer).to eq "\x01\x02"
        pkt = reader.read
        expect(pkt).to be_nil
        reader.close()
        FileUtils.rm_f 'test_log.bin'
      end

      it "cycles the log when it a size" do
        time = Time.now.to_nsec_from_epoch
        target_name = 'TGT'
        packet_name = 'PKT'
        pkt = Packet.new(target_name, packet_name)
        pkt.buffer = "\x01\x02\x03\x04"
        label = 'test'

        # Figure out the exact size of the file using PacketLogWriter constants
        file_size = PacketLogWriter::OPENC3_FILE_HEADER.length
        # The target and packet declarations are only repeated once per target / packet
        tmp = Array.new(PacketLogWriter::OPENC3_TARGET_DECLARATION_PACK_ITEMS, 0)
        data = tmp.pack(PacketLogWriter::OPENC3_TARGET_DECLARATION_PACK_DIRECTIVE)
        file_size += data.length + target_name.length
        tmp = Array.new(PacketLogWriter::OPENC3_PACKET_DECLARATION_PACK_ITEMS, 0)
        data = tmp.pack(PacketLogWriter::OPENC3_PACKET_DECLARATION_PACK_DIRECTIVE)
        file_size += data.length + packet_name.length

        # Set the file size to contain exactly two packets
        tmp = Array.new(PacketLogWriter::OPENC3_PACKET_PACK_ITEMS, 0)
        data = tmp.pack(PacketLogWriter::OPENC3_PACKET_PACK_DIRECTIVE)
        file_size += 2 * (data.length + pkt.buffer.length)

        plw = PacketLogWriter.new(@log_dir, label, true, nil, file_size)
        plw.write(:RAW_PACKET, :TLM, target_name, packet_name, time, false, pkt.buffer, nil, '0-0')
        time += 1_000_000_000
        plw.write(:RAW_PACKET, :TLM, target_name, packet_name, time, false, pkt.buffer, nil, '0-0')
        time += 1_000_000_000
        sleep 0.1

        # At this point we've written two packets ... our file should be full but not closed
        expect(plw.instance_variable_get(:@file_size)).to eq file_size
        expect(@files.keys.length).to eq 0 # No files have been written out

        # One more write should cause the first file to close and new one to open
        plw.write(:RAW_PACKET, :TLM, target_name, packet_name, time, false, pkt.buffer, nil, '0-0')
        sleep 0.2
        expect(@files.keys.length).to eq 1 # Initial files

        threads = plw.shutdown
        threads.each { |t| t.join }
        expect(@files.keys.length).to eq 2
      end

      it "cycles the log after a set amount of time" do
        # Monkey patch the constant so the test doesn't take forever
        # Fortify says Access Specifier Manipulation
        # but this is test code only
        default_cycle_time_interval = LogWriter::CYCLE_TIME_INTERVAL
        LogWriter.__send__(:remove_const, :CYCLE_TIME_INTERVAL)
        LogWriter.const_set(:CYCLE_TIME_INTERVAL, 0.1)

        time = Time.now.to_nsec_from_epoch
        label = 'test'
        plw = PacketLogWriter.new(@log_dir, label, true, 1, nil) # cycle every sec
        # Write over ~2.2s to get 2 cycles (need 2 full seconds elapsed)
        11.times do
          plw.write(:RAW_PACKET, :TLM, 'TGT1', 'PKT1', time, true, "\x01\x02", nil, '0-0')
          time += 200_000_000
          sleep 0.2
        end
        threads = plw.shutdown
        threads.each { |t| t.join }
        # Since we wrote about 2.2s we should see 2 separate cycles
        expect(@files.keys.length).to eq 2

        # Monkey patch the constant back to the default
        # Fortify says Access Specifier Manipulation
        # but this is test code only
        LogWriter.__send__(:remove_const, :CYCLE_TIME_INTERVAL)
        LogWriter.const_set(:CYCLE_TIME_INTERVAL, default_cycle_time_interval)
      end

      it "handles errors creating the log file" do
        capture_io do |stdout|
          allow(File).to receive(:new) { raise "Error" }
          plw = PacketLogWriter.new(@log_dir, "test")
          plw.write(:RAW_PACKET, :TLM, 'TGT1', 'PKT1', Time.now.to_nsec_from_epoch, true, "\x01\x02", nil, '0-0')
          sleep 0.1
          plw.stop
          expect(stdout.string).to include("ERROR")
          threads = plw.shutdown
          threads.each { |t| t.join }
        end
      end

      it "handles errors closing the log file" do
        capture_io do |stdout|
          allow_any_instance_of(File).to receive(:close).and_raise('Nope')
          plw = PacketLogWriter.new(@log_dir, "test")
          plw.write(:RAW_PACKET, :TLM, 'TGT1', 'PKT1', Time.now.to_nsec_from_epoch, true, "\x01\x02", nil, '0-0')
          sleep 0.1
          plw.stop
          expect(stdout.string).to match("Error closing")
          threads = plw.shutdown
          threads.each { |t| t.join }
        end
      end

      it "raises an error after #{PacketLogWriter::OPENC3_MAX_TARGET_INDEX} targets" do
        capture_io do |stdout|
          plw = PacketLogWriter.new(@log_dir, "test")
          # Plus 2 because 0 to MAX are all valid so +1 is ok and +2 errors
          (PacketLogWriter::OPENC3_MAX_TARGET_INDEX + 2).times do |i|
            plw.write(:RAW_PACKET, :TLM, "TGT#{i}", "PKT", Time.now.to_nsec_from_epoch, true, "\x01\x02", nil, '0-0')
          end
          expect(stdout.string).to match("Target Index Overflow")
          threads = plw.shutdown
          threads.each { |t| t.join }
        end
      end

      it "raises an error after #{PacketLogWriter::OPENC3_MAX_PACKET_INDEX} packets" do
        capture_io do |stdout|
          plw = PacketLogWriter.new(@log_dir, "test")
          # Plus 2 because 0 to MAX are all valid so +1 is ok and +2 errors
          (PacketLogWriter::OPENC3_MAX_PACKET_INDEX + 2).times do |i|
            plw.write(:RAW_PACKET, :TLM, "TGT", "PKT#{i}", Time.now.to_nsec_from_epoch, true, "\x01\x02", nil, '0-0')
          end
          expect(stdout.string).to match("Packet Index Overflow")
          threads = plw.shutdown
          threads.each { |t| t.join }
        end
      end
    end

    describe "start" do
      it "enables logging" do
        plw = PacketLogWriter.new(@log_dir, 'test', false) # Logging not enabled
        plw.write(:RAW_PACKET, :CMD, 'TGT', 'CMD', Time.now.to_nsec_from_epoch, true, "\x01\x02", nil, '0-0')
        expect(plw.instance_variable_get(:@file_size)).to eq 0

        plw.start # Enable logging
        plw.write(:RAW_PACKET, :CMD, 'TGT', 'CMD', Time.now.to_nsec_from_epoch, true, "\x01\x02", nil, '0-0')
        expect(plw.instance_variable_get(:@file_size)).to_not eq 0

        threads = plw.shutdown
        threads.each { |t| t.join }
        expect(@files.keys.length).to eq 1
      end
    end

    describe "shutdown" do
      it "closes the file and writes out the buffer" do
        plw = PacketLogWriter.new(@log_dir, 'test')
        plw.write(:RAW_PACKET, :CMD, 'TGT', 'CMD', Time.now.to_nsec_from_epoch, true, "\x01\x02", nil, '0-0')
        expect(plw.instance_variable_get(:@file_size)).to_not eq 0

        threads = plw.shutdown
        threads.each { |t| t.join }
        expect(plw.instance_variable_get(:@file_size)).to eq 0
        expect(@files.keys.length).to eq 1
      end

      it "closes the file cleanly even if no packet written" do
        plw = PacketLogWriter.new(@log_dir, 'test')
        plw.start_new_file
        expect(plw.instance_variable_get(:@file_size)).to eq PacketLogWriter::OPENC3_FILE_HEADER.length
        capture_io do |stdout|
          threads = plw.shutdown
          threads.each { |t| t.join }
          expect(stdout.string).to include("Log File Closed :")
          # No error even though no packets were written
          expect(stdout.string).to_not include("Error closing")
        end
        expect(@files.keys.length).to eq 0
      end
    end

    describe "multiple db_shards" do
      before(:each) do
        mock_redis()
        # INST lives on db_shard 1 while SYSTEM stays on db_shard 0
        TargetModel.new(name: "INST", scope: "DEFAULT", db_shard: 1).create
        TargetModel.new(name: "SYSTEM", scope: "DEFAULT", db_shard: 0).create
      end

      it "trims each topic on its target's db_shard" do
        # Check the cleanup times quickly rather than every 10s
        stub_const("OpenC3::LogWriter::CYCLE_TIME_INTERVAL", 0.01)
        trimmed = Queue.new
        allow(EphemeralStore.instance(db_shard: 0)).to receive(:trim_topic) { |topic, minid, *| trimmed << [0, topic, minid] }
        allow(EphemeralStore.instance(db_shard: 1)).to receive(:trim_topic) { |topic, minid, *| trimmed << [1, topic, minid] }
        plw = PacketLogWriter.new(@log_dir, 'test')
        plw.cleanup_offsets << { "DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS" => "1-0", "DEFAULT__DECOM__{SYSTEM}__META" => "2-0" }
        plw.cleanup_times << (Time.now - 1)
        results = []
        2.times { results << trimmed.pop(timeout: 3) }
        plw.shutdown.each { |thread| thread.join }
        expect(results).to contain_exactly([1, "DEFAULT__TELEMETRY__{INST}__HEALTH_STATUS", "1-0"], [0, "DEFAULT__DECOM__{SYSTEM}__META", "2-0"])
      end

      it "looks up the target's db_shard in the topic's scope" do
        # The same target name is on db_shard 1 in DEFAULT but db_shard 2 in OTHER
        TargetModel.new(name: "INST", scope: "OTHER", db_shard: 2).create
        stub_const("OpenC3::LogWriter::CYCLE_TIME_INTERVAL", 0.01)
        trimmed = Queue.new
        [0, 1, 2].each do |db_shard|
          allow(EphemeralStore.instance(db_shard: db_shard)).to receive(:trim_topic) { |topic, minid, *| trimmed << [db_shard, topic, minid] }
        end
        plw = PacketLogWriter.new(@log_dir, 'test')
        plw.cleanup_offsets << { "OTHER__TELEMETRY__{INST}__HEALTH_STATUS" => "1-0" }
        plw.cleanup_times << (Time.now - 1)
        result = trimmed.pop(timeout: 3)
        plw.shutdown.each { |thread| thread.join }
        expect(result).to eql [2, "OTHER__TELEMETRY__{INST}__HEALTH_STATUS", "1-0"]
      end
    end
  end
end
