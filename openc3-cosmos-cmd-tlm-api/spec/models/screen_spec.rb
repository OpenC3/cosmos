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

require 'rails_helper'
require 'openc3/utilities/target_file'

RSpec.describe Screen, :type => :model do
  before(:each) do
    mock_redis()
    ENV.delete('OPENC3_LOCAL_MODE')
  end

  describe "self.all" do
    before(:each) do
      allow(OpenC3::TargetModel).to receive(:names).with(scope: 'DEFAULT').and_return(['INST'])
    end

    it "strips the modified marker from the returned names" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(
        ['INST/screens/screen1.txt', 'INST/screens/screen2.txt*']
      )
      expect(Screen.all('DEFAULT')).to eql(['INST/screens/screen1.txt', 'INST/screens/screen2.txt'])
    end

    it "keeps a '*' which is part of the filename" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(
        ['INST/screens/scr*een.txt', 'INST/screens/scr*een.txt*']
      )
      # Both list entries resolve to the same underlying file
      expect(Screen.all('DEFAULT')).to eql(['INST/screens/scr*een.txt', 'INST/screens/scr*een.txt'])
    end

    it "lists screens in subdirectories of screens" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(
        ['INST/screens/screen1.txt', 'INST/screens/sub/screen2.txt', 'INST/screens/sub/dir/screen3.txt*',
         'INST/screens/sub/_partial.txt']
      )
      expect(Screen.all('DEFAULT')).to eql(
        ['INST/screens/screen1.txt', 'INST/screens/sub/screen2.txt', 'INST/screens/sub/dir/screen3.txt']
      )
    end

    it "ignores a screens folder outside the top of the target" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(
        ['INST/screens/screen1.txt', 'INST/procedures/screens/other.txt']
      )
      expect(Screen.all('DEFAULT')).to eql(['INST/screens/screen1.txt'])
    end
  end

  describe "self.find" do
    it "downcases the screen name and requests the screen file" do
      expect(Screen).to receive(:body).with('DEFAULT', 'INST/screens/adcs.txt').and_return('SCREEN')
      expect(Screen.find('DEFAULT', 'INST', 'ADCS')).to eql('SCREEN')
    end

    it "strips the modified marker from the screen name" do
      expect(Screen).to receive(:body).with('DEFAULT', 'INST/screens/adcs.txt').and_return('SCREEN')
      expect(Screen.find('DEFAULT', 'INST', 'ADCS*')).to eql('SCREEN')
    end

    it "keeps a '*' which is part of the screen name" do
      expect(Screen).to receive(:body).with('DEFAULT', 'INST/screens/ad*cs.txt').and_return('SCREEN')
      expect(Screen.find('DEFAULT', 'INST', 'AD*CS*')).to eql('SCREEN')
    end

    it "does not list the target's files when the lowercase screen exists" do
      expect(OpenC3::TargetFile).not_to receive(:all)
      expect(Screen).to receive(:body).with('DEFAULT', 'INST/screens/sub/adcs.txt').and_return('SCREEN')
      expect(Screen.find('DEFAULT', 'INST', 'SUB/ADCS')).to eql('SCREEN')
    end

    it "finds a top level screen with a mixed case filename" do
      expect(OpenC3::TargetFile).to receive(:all).with('DEFAULT', ['screens'], target: 'INST').and_return(
        ['INST/screens/Adcs.txt*', 'INST/screens/other.txt']
      )
      expect(Screen).to receive(:body).with('DEFAULT', 'INST/screens/adcs.txt').and_return(nil)
      expect(Screen).to receive(:body).with('DEFAULT', 'INST/screens/Adcs.txt').and_return('SCREEN')
      expect(Screen.find('DEFAULT', 'INST', 'ADCS')).to eql('SCREEN')
    end

    it "finds a screen in a mixed case subdirectory and filename" do
      expect(OpenC3::TargetFile).to receive(:all).with('DEFAULT', ['screens'], target: 'INST').and_return(
        ['INST/procedures/screens/MyDir/Screen.txt', 'INST/screens/adcs.txt', 'INST/screens/MyDir/Nested/Screen.txt*']
      )
      expect(Screen).to receive(:body).with('DEFAULT', 'INST/screens/mydir/nested/screen.txt').and_return(nil)
      expect(Screen).to receive(:body).with('DEFAULT', 'INST/screens/MyDir/Nested/Screen.txt').and_return('SCREEN')
      expect(Screen.find('DEFAULT', 'INST', 'MYDIR/NESTED/SCREEN*')).to eql('SCREEN')
    end

    it "returns nil if no file matches" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(['INST/screens/adcs.txt', 'INST/procedures/screens/nope.txt'])
      expect(Screen).to receive(:body).with('DEFAULT', 'INST/screens/nope.txt').and_return(nil)
      expect(Screen.find('DEFAULT', 'INST', 'NOPE')).to be_nil
    end

    it "rejects names that leave the screens folder or have empty parts" do
      expect(Screen).not_to receive(:body)
      ['../ADCS', 'SUB/../../ADCS', '/ADCS', 'SUB//ADCS', 'SUB/./ADCS', 'SUB/', ''].each do |name|
        expect { Screen.find('DEFAULT', 'INST', name) }.to raise_error(ArgumentError, /Invalid target file name/)
      end
    end
  end

  describe "self.destroy" do
    it "downcases the screen name and deletes the screen file" do
      allow(OpenC3::TargetFile).to receive(:all).and_return([])
      expect(OpenC3::TargetFile).to receive(:destroy).with('DEFAULT', 'INST/screens/adcs.txt')
      Screen.destroy('DEFAULT', 'INST', 'ADCS')
    end

    it "deletes a mixed case screen without regard to case" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(['INST/screens/MyDir/Screen.txt*'])
      expect(OpenC3::TargetFile).to receive(:destroy).with('DEFAULT', 'INST/screens/MyDir/Screen.txt')
      Screen.destroy('DEFAULT', 'INST', 'MYDIR/SCREEN')
    end
  end

  describe "self.create" do
    it "replaces an existing mixed case screen without regard to case" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(['INST/screens/Adcs.txt', 'INST/screens/MyDir/Screen.txt'])
      expect(OpenC3::TargetFile).to receive(:create).with('DEFAULT', 'INST/screens/Adcs.txt', 'SCREEN')
      expect(OpenC3::TargetFile).to receive(:create).with('DEFAULT', 'INST/screens/MyDir/Screen.txt', 'SCREEN')
      Screen.create('DEFAULT', 'INST', 'ADCS', 'SCREEN')
      Screen.create('DEFAULT', 'INST', 'MYDIR/SCREEN', 'SCREEN')
    end

    it "adds a lowercase screen to an existing subdirectory without regard to case" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(['INST/screens/MyDir/other.txt'])
      expect(OpenC3::TargetFile).to receive(:create).with('DEFAULT', 'INST/screens/MyDir/adcs.txt', 'SCREEN')
      Screen.create('DEFAULT', 'INST', 'MYDIR/ADCS', 'SCREEN')
    end

    it "keeps the case of a new subdirectory and lowercases the filename" do
      allow(OpenC3::TargetFile).to receive(:all).and_return(['INST/screens/adcs.txt'])
      expect(OpenC3::TargetFile).to receive(:create).with('DEFAULT', 'INST/screens/NewDir/Sub/new.txt', 'SCREEN')
      Screen.create('DEFAULT', 'INST', 'NewDir/Sub/NEW', 'SCREEN')
    end

    it "rejects a name ending in a slash" do
      expect(OpenC3::TargetFile).not_to receive(:create)
      expect { Screen.create('DEFAULT', 'INST', 'SUB/', 'SCREEN') }.to raise_error(ArgumentError, /Invalid target file name/)
    end
  end
end
