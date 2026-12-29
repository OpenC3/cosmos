/*
# Copyright 2021 Ball Aerospace & Technologies Corp.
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
*/

import { OpenC3Api } from '@openc3/js-common/services'
import { getKeywords, groupBy, escapeRegExp } from './utilities'

const toKeywordRegex = (word) => {
  // create regex to find the opening of a ruby method call
  const prefix = '(^|[{\\(\\s])' // Allowable characters before the method name: start of line or { or ( or a space
  const call = '((\\s.+)|(\\(.+\\)))' // A method call and its arguments
  return new RegExp(`${prefix}${escapeRegExp(word)}${call}`)
}
const interpolatedStringRegex = /\{/
const alternateSyntaxRegex = /['"],\s?['"]/

export default class MnemonicChecker {
  constructor() {
    this.api = new OpenC3Api()

    this.targets = {}
    this.api
      .get_target_names()
      .then((response) => {
        response.forEach((target) => {
          this.targets[target] = {
            cmd: null,
            tlm: null,
          }
        })
      })
      .catch(console.error)

    this.cmdKeywordExpressions = []
    getKeywords('cmd')
      .then((response) => {
        this.cmdKeywordExpressions = response.data.map(toKeywordRegex)
      })
      .catch(console.error)

    this.tlmKeywordExpressions = []
    getKeywords('tlm')
      .then((response) => {
        this.tlmKeywordExpressions = response.data.map(toKeywordRegex)
      })
      .catch(console.error)
  }

  async checkText(text) {
    const { linesToCheck, linesToSkip } = text.split('\n').reduce(
      (result, line, index) => {
        line = line.trim()
        if (line.match(/^#/)) {
          return result
        }
        // Strip trailing comments to avoid matching keywords in comments
        // This handles both Ruby (# comment) and Python (# comment) style
        // Be careful not to strip # inside strings
        const commentMatch = line.match(
          /^([^#'"]*(?:(?:"[^"]*"|'[^']*')[^#'"]*)*)(#.*)$/,
        )
        const lineWithoutComment = commentMatch ? commentMatch[1].trim() : line

        const cmdMatch = this.cmdKeywordExpressions.reduce((found, regex) => {
          return found || lineWithoutComment.match(regex)
        }, null)
        const tlmMatch = this.tlmKeywordExpressions.reduce((found, regex) => {
          return found || lineWithoutComment.match(regex)
        }, null)
        if (!cmdMatch && !tlmMatch) {
          return result
        }

        const matchResult = cmdMatch || tlmMatch
        // Use capture group 2 which contains the full call arguments
        // Group 2 is always defined when matched: ((\s.+)|(\(.+\)))
        // Groups 3 and 4 are alternates and only one will be defined
        const matchStr = matchResult[2]
        if (!matchStr) {
          return result
        }

        const parenOrSpaceMatch = matchStr.match(/[\(\s)]/)
        if (!parenOrSpaceMatch) {
          return result
        }

        // Trim off leading `(` or space and everything from the first `)`
        let mnemonicMatch = matchStr.substring(parenOrSpaceMatch.index + 1)
        const closeParenIndex = mnemonicMatch.indexOf(')')
        if (closeParenIndex !== -1) {
          mnemonicMatch = mnemonicMatch.substring(0, closeParenIndex)
        }

        if (mnemonicMatch.match(interpolatedStringRegex)) {
          result.linesToSkip.push(index + 1)
          return result
        }

        const usingAlternateSyntax = !!mnemonicMatch.match(alternateSyntaxRegex)

        // For space-based syntax (command as a single string like "TARGET PACKET with PARAM value"),
        // extract only the content within the first quoted string to avoid including
        // Ruby/Python keyword arguments like queue: or queue=
        if (!usingAlternateSyntax) {
          const firstQuote = mnemonicMatch.match(/^['"]/)
          if (firstQuote) {
            const quoteChar = firstQuote[0]
            const closingQuoteIndex = mnemonicMatch.indexOf(quoteChar, 1)
            if (closingQuoteIndex > 0) {
              mnemonicMatch = mnemonicMatch.substring(1, closingQuoteIndex)
            }
          }
        }

        const mnemonicParts = mnemonicMatch.split(
          usingAlternateSyntax ? ',' : ' ',
        )
        if (mnemonicParts.length < 2) {
          return result // TODO: is this right? Maybe put an error on lineObj?
        }

        const mnemonic = {
          target: mnemonicParts[0],
          packet: mnemonicParts[1],
        }
        if (tlmMatch) {
          mnemonic.item = mnemonicParts[2]
        } else {
          const mnemonicParams = mnemonicParts.slice(2)
          if (usingAlternateSyntax) {
            mnemonic.params = mnemonicParams.map(
              (param) => param.split('=>')[0],
            )
          } else {
            mnemonic.params = mnemonicParams.filter((token, index) => index % 2)
          }
        }

        // Clean up the quotes and whitespace from the parts of the mnemonic
        for (const property in mnemonic) {
          if (typeof mnemonic[property] === 'string') {
            mnemonic[property] = mnemonic[property].replace(/['"]/g, '').trim()
          } else {
            mnemonic[property] = mnemonic[property].map((item) =>
              item.replace(/['"]/g, '').trim(),
            )
          }
        }

        // A role such as $BUS has no target until the script runs
        if (mnemonic.target.startsWith('$')) {
          result.linesToSkip.push(index + 1)
          return result
        }

        result.linesToCheck.push({
          line,
          mnemonic,
          lineNumber: index + 1,
        })
        return result
      },
      { linesToCheck: [], linesToSkip: [] },
    )

    const problems = await this._checkLines(linesToCheck)
    return {
      skipped: linesToSkip.sort(),
      problems: problems.sort((a, b) => a.lineNumber - b.lineNumber),
    }
  }

  // Fetch (in parallel) any tlm/cmd packet data not yet cached for a target
  async _loadTargetData(target, lineObjs) {
    const needed = new Set(
      lineObjs.map((lineObj) => (lineObj.mnemonic.item ? 'tlm' : 'cmd')),
    )
    await Promise.all(
      [...needed]
        .filter((cmdOrTlm) => !this.targets[target][cmdOrTlm])
        .map(async (cmdOrTlm) => {
          const method = cmdOrTlm === 'tlm' ? 'get_all_tlm' : 'get_all_cmds'
          const response = await this.api[method](target)
          this.targets[target][cmdOrTlm] = response.reduce(
            (result, packetInfo) => {
              result[packetInfo.packet_name] = packetInfo.items.map(
                (item) => item.name,
              )
              return result
            },
            {},
          )
        }),
    )
  }

  async _checkLines(linesToCheck) {
    const problemLines = []
    const targetGroups = groupBy(
      linesToCheck,
      (lineObj) => lineObj.mnemonic.target,
    )
    // Load all needed packet data up front so the checks below are synchronous
    await Promise.all(
      Object.keys(targetGroups)
        .filter((target) => this.targets[target])
        .map((target) => this._loadTargetData(target, targetGroups[target])),
    )
    for (const target in targetGroups) {
      if (!this.targets[target]) {
        for (const lineObj of targetGroups[target]) {
          problemLines.push({
            ...lineObj,
            error: `Target "${target}" does not exist.`,
          })
        }
        continue
      }
      const packetGroups = groupBy(
        targetGroups[target],
        (lineObj) => lineObj.mnemonic.packet,
      )
      for (const packet in packetGroups) {
        for (const lineObj of packetGroups[packet]) {
          const cmdOrTlm = lineObj.mnemonic.item ? 'tlm' : 'cmd'
          const items = this.targets[target][cmdOrTlm][packet]
          if (!items) {
            problemLines.push({
              ...lineObj,
              error: `${
                cmdOrTlm === 'tlm' ? 'Packet' : 'Command'
              } "${target} ${packet}" does not exist.`,
            })
            continue
          }
          if (lineObj.mnemonic.item) {
            if (!items.some((item) => item === lineObj.mnemonic.item)) {
              problemLines.push({
                ...lineObj,
                error: `Item "${target} ${packet} ${lineObj.mnemonic.item}" does not exist.`,
              })
              continue
            }
          } else {
            for (const param of lineObj.mnemonic.params) {
              if (!items.some((item) => item === param)) {
                problemLines.push({
                  ...lineObj,
                  error: `Command "${target} ${packet}" param "${param}" does not exist.`,
                })
                continue
              }
            }
          }
        }
      }
    }
    return problemLines
  }
}
