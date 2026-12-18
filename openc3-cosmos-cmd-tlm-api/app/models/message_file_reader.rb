# encoding: ascii-8bit

# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

require 'openc3/utilities/bucket_utilities'
require_relative 'message_log_reader'

class MessageFileReader
  FILE_TIMESTAMP_FORMAT = "%Y%m%d%H%M%S%N"
  DIRECTORY_TIMESTAMP_FORMAT = "%Y%m%d"
  # See StreamingObjectFileReader::PREFETCH_FILES
  # @return [Integer] OPENC3_STREAMING_PREFETCH_FILES (default 10), at least 0
  def self.prefetch_files_setting
    [(ENV['OPENC3_STREAMING_PREFETCH_FILES'] || 10).to_i, 0].max
  end
  PREFETCH_FILES = prefetch_files_setting

  def initialize(start_time:, end_time:, scope:)
    @scope = scope
    @start_time = start_time # nsec
    @end_time = end_time # nsec
    @start_time_object = nil
    @start_time_object = Time.from_nsec_from_epoch(start_time)
    @end_time_object = nil
    @end_time_object = Time.from_nsec_from_epoch(end_time) if end_time
    @current_time_object = @start_time_object
    @historical_file_list = {}
    @file_start_times = {}
    build_file_list(overlap: true)
    prefetch()
    @open_readers = []
    @extend_file_list = true
  end

  def each
    while true
      log_entry = read()
      if log_entry
        time = log_entry['time'].to_i
        next if time < @start_time
        # If we reach the end_time that means we found all the packets we asked for
        # This can be used by callers to know they are done reading
        return true if @end_time and time > @end_time
        yield log_entry
      else
        break
      end
    end
    return false
  ensure
    close()
  end

  # Release every file still open. next_log_entry only unreserves a file once
  # its reader runs out of entries, so returning early -- reaching @end_time, or
  # the caller breaking out of each to cancel -- would otherwise leak those
  # reservations for the life of the process, keeping the files on disk and out
  # of reach of BucketFileCache's age out sweep.
  def close
    @open_readers.each do |reader|
      reader.close
      BucketFileCache.unreserve(reader.bucket_file)
    end
    @open_readers = []
  end

  def read
    extend_file_list() if @extend_file_list and @file_list.empty?
    return next_log_entry()
  end

  # Lists the bucket once more after every file found so far has been opened,
  # to pick up files uploaded since the stream started. This runs at the start
  # of a read rather than while opening files, so it happens after the entries
  # already read have been sent rather than before the first one.
  def extend_file_list
    build_file_list()
    @extend_file_list = false
    prefetch()
  end

  # Opens the files that could hold an entry at or before next_time, in start
  # time order. A log file's start time is the earliest entry in it, so a file
  # starting after next_time can wait. With nothing open (next_time nil) it
  # opens the earliest file left.
  #
  # @param next_time [Integer|nil] Time in nsec of the earliest entry waiting in an open file
  # @return [Boolean] Whether any file was opened
  def open_current_files(next_time = nil)
    opened = false
    while (bucket_path = @file_list[0])
      break if next_time and file_start_time(bucket_path) > next_time

      @file_list.shift
      @file_start_times.delete(bucket_path)
      reader = open_file(bucket_path)
      opened = true
      time = reader.next_entry_time
      next_time = time if time and (next_time.nil? or time < next_time)
    end
    prefetch() if opened
    return opened
  end

  def next_log_entry
    while true
      next_reader, next_time = earliest_reader()
      # Opening a file can put an earlier entry ahead of next_reader's
      break unless open_current_files(next_time)
    end
    return nil unless next_reader

    log_entry = next_reader.read
    @current_time_object = Time.from_nsec_from_epoch(log_entry['time'].to_i)
    return log_entry
  end

  # Finds the open reader with the earliest entry, and closes and releases the
  # readers that have run out of entries.
  #
  # @return [Array<MessageLogReader|nil, Integer|nil>] The reader and its entry time in nsec
  def earliest_reader
    next_time = nil
    next_reader = nil
    closed_readers = nil
    @open_readers.each do |reader|
      time = reader.next_entry_time
      if time
        if next_time.nil? or time < next_time
          next_time = time
          next_reader = reader
        end
      else
        reader.close
        BucketFileCache.unreserve(reader.bucket_file)
        closed_readers ||= []
        closed_readers << reader
      end
    end
    if closed_readers
      closed_readers.each do |reader|
        @open_readers.delete(reader)
      end
    end
    return next_reader, next_time
  end

  def open_file(bucket_path)
    bucket_file = BucketFileCache.reserve(bucket_path)
    reader = MessageLogReader.new(bucket_file)
    reader.open(bucket_file.local_path)
    @open_readers << reader
    return reader
  end

  # Queue the next few files for background download
  def prefetch
    BucketFileCache.hint(@file_list.first(PREFETCH_FILES)) unless @file_list.empty?
  end

  def build_file_list(overlap: false)
    list = []
    prefix = "#{@scope}/text_logs/openc3_log_messages"
    list.concat(OpenC3::BucketUtilities.files_between_time(ENV['OPENC3_LOGS_BUCKET'], prefix, @start_time_object, @end_time_object, file_suffix: ".txt", overlap: overlap))

    @file_list = list.uniq.reject { |file| @historical_file_list[file] }
    @file_list.each { |file| @historical_file_list[file] = true }
    @file_list.sort_by! { |file| [file_start_time(file), file] }
  end

  # @return [Integer] Start time in nsec from the file name, parsed once per file
  def file_start_time(bucket_path)
    @file_start_times[bucket_path] ||= get_file_times(bucket_path)[0].to_nsec_from_epoch
  end

  def get_file_times(bucket_path)
    basename = File.basename(bucket_path)
    file_start_timestamp, file_end_timestamp, other = basename.split("__")
    file_start_time_object = DateTime.strptime(file_start_timestamp, FILE_TIMESTAMP_FORMAT).to_time
    file_end_time_object = DateTime.strptime(file_end_timestamp, FILE_TIMESTAMP_FORMAT).to_time
    return file_start_time_object, file_end_time_object
  end
end
