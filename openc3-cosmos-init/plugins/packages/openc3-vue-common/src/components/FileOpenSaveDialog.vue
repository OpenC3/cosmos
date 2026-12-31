<!--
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
-->

<template>
  <v-dialog
    v-model="show"
    persistent
    width="800"
    @keydown.enter="disableButtons ? null : success()"
    @keydown.esc="disableButtons ? null : (show = false)"
    @keydown.up="moveSelection($event, -1)"
    @keydown.down="moveSelection($event, 1)"
  >
    <v-card class="file-open-save-card d-flex flex-column">
      <form class="d-flex flex-column" @submit.prevent="success">
        <v-toolbar height="24">
          <v-spacer />
          <span> {{ title }} </span>
          <v-spacer />
          <v-progress-linear
            :active="disableButtons"
            indeterminate
            location="bottom"
            absolute
          />
        </v-toolbar>
        <v-card-text class="overflow-y-auto">
          <div class="pa-3">
            <v-row>{{ helpText }} </v-row>
            <v-row density="compact" class="mt-5">
              <v-text-field
                v-model="search"
                flat
                autofocus
                hide-details
                clearable
                label="Search"
                prepend-inner-icon="mdi-magnify"
                density="compact"
                data-test="file-open-save-search"
              />
            </v-row>
            <div ref="treeContainer" class="overflow-y-auto tree-container">
              <tree-node
                v-for="node in items"
                :key="`${node.id}`"
                :node="node"
                :search="search"
                :type="type"
                :selected="type === 'open' ? selectedFile : null"
                @request="activeFile"
                @delete="deleteTemp"
              ></tree-node>
            </div>
            <v-row class="my-2">
              <v-text-field
                v-model="selectedFile"
                hide-details
                label="Filename"
                data-test="file-open-save-filename"
                :disabled="disableButtons || type === 'open'"
              />
            </v-row>
            <v-row density="compact">
              <div
                v-show="error"
                class="my-2 text-red overflow-y-auto error-container"
                style="white-space: pre-line"
              >
                {{ error }}
              </div>
            </v-row>
          </div>
        </v-card-text>
        <v-card-actions>
          <v-spacer />
          <v-btn
            variant="outlined"
            class="mx-2"
            data-test="file-open-save-cancel-btn"
            :disabled="disableButtons"
            @click="show = false"
          >
            Cancel
          </v-btn>
          <v-btn
            ref="submitBtn"
            type="submit"
            color="primary"
            variant="elevated"
            class="mx-2"
            data-test="file-open-save-submit-btn"
            :disabled="disableButtons || !!error"
            @click.prevent="success"
          >
            {{ submit }}
          </v-btn>
        </v-card-actions>
      </form>
    </v-card>
  </v-dialog>
</template>

<script>
import { Api } from '@openc3/js-common/services'
import { fileIcon } from '@/util/fileIcon'
import TreeNode from './TreeNode.vue'

export default {
  components: {
    TreeNode,
  },
  props: {
    type: {
      type: String,
      required: true,
      validator: function (value) {
        // The value must match one of these strings
        return ['open', 'save'].indexOf(value) !== -1
      },
    },
    apiUrl: {
      type: String,
      default: null,
    }, // Base API URL for use with scripts or cmd-tlm
    requireTargetParentDir: Boolean, // Require that the save filename be nested in a directory with the name of a target
    inputFilename: {
      type: String,
      default: null,
    }, // passed if this is a 'save' dialog
    modelValue: Boolean,
    customHelpText: {
      type: String,
      default: null,
    }, // Optional custom help text to display
  },
  emits: ['update:modelValue', 'error', 'clear-temp', 'file', 'filename'],
  data() {
    return {
      tree: [],
      items: [],
      search: null,
      selectedFile: null,
      disableButtons: true,
      targets: [],
      targetsRetrieved: [],
    }
  },
  computed: {
    show: {
      get() {
        return this.modelValue
      },
      set(value) {
        this.$emit('update:modelValue', value)
      },
    },
    title: function () {
      if (this.type === 'open') {
        return 'File Open'
      } else {
        return 'File Save As...'
      }
    },
    submit: function () {
      if (this.type === 'open') {
        return 'OPEN'
      } else {
        return 'SAVE'
      }
    },
    helpText: function () {
      if (this.customHelpText) {
        return this.customHelpText
      }
      if (this.type === 'open') {
        return 'Click on folders to open them and then click a file to select it before clicking Open. Use the search box to filter the results. Use the Up and Down arrow keys to select a file and Enter to open it.'
      } else {
        return 'Click on the folder to save into. Then complete the filename path with the desired name. Use the search box to filter the results.'
      }
    },
    error: function () {
      if (this.selectedFile === '' || this.selectedFile === null) {
        return 'No file selected must select a file'
      }
      if (
        !this.selectedFile.match(this.validFilenameRegex) ||
        this.selectedFile.match(/\.\.|\/\/|\.\/|\/\./) // Block .'s and /'s next to each other (block path traversal)
      ) {
        let message = `${this.selectedFile} is not a valid filename. Must `
        if (this.requireTargetParentDir) {
          message += 'be in a target directory and '
        }
        message +=
          'only contain alphanumeric characters (including !-_.*) and a valid extension.\n\n' +
          'For example: TGT1/procedures/test.py or TGT2/lib/inst.rb'
        return message
      }
      if (this.type === 'save' && this.selectedFile.match(/\*$/)) {
        let message = `${this.selectedFile} is not a valid filename. Must not end in '*'.`
        return message
      }
      return null
    },
    validFilenameRegex: function () {
      const alphanumeric = '0-9a-zA-Z'
      const charset = `${alphanumeric}\\/\\!\\-\\_\\.\\*\\'\\(\\)` // From https://docs.aws.amazon.com/AmazonS3/latest/userguide/object-keys.html a-z A-Z 0-9 / ! - _ . * ' ( )
      let expression = `[${charset}]+\\.[${alphanumeric}]+`
      if (this.requireTargetParentDir) {
        const targets = `(${this.targets.join('|')})`
        expression = `\\/?${targets}\\/${expression}`
      }
      return new RegExp(expression)
    },
  },
  async created() {
    const response = await Api.get('/openc3-api/targets')
    this.targets = response.data
    this.targets.push('__TEMP__') // Also support __TEMP__
    const loadPromises = this.targets.map((target) => {
      // Name not found so push the item and add a children array
      this.items.push({
        id: target,
        disabled: true,
        title: target,
        children: [],
        path: target,
      })
      // Load the targets 1 by 1 in the background
      return this.loadFiles(target)
    })
    await Promise.all(loadPromises)
    this.disableButtons = false
  },
  methods: {
    calcIcon: function (filename) {
      return fileIcon(filename)
    },
    loadFiles: async function (target) {
      try {
        const response = await Api.get(this.apiUrl, { params: { target } })
        if (response.data.length === 0) {
          // Delete from items since there is no data
          this.items = this.items.filter((item) => item.id !== target)
          return
        }
        for (let file of response.data.sort()) {
          // Make a copy of the entire file path before calling insertFile
          // because insertFile does recursion and needs the original path
          this.filepath = file
          this.insertFile(this.items, 2, file)
        }
        if (this.inputFilename) {
          this.selectedFile = this.inputFilename
        }
        // Enable the target we just populated
        const index = this.items.findIndex((item) => item.id === target)
        if (index !== -1) {
          this.items[index].disabled = false
        }
      } catch (error) {
        this.$emit('error', `Failed to connect to OpenC3. ${error}`)
      }
    },
    clear: function () {
      this.show = false
      this.overwrite = false
      this.disableButtons = false
    },
    activeFile: function (file) {
      if (file.length === 0) {
        this.selectedFile = null
      } else {
        // Search through items to find the item with id
        let path = this.findItem(this.items, file.id)
        if (this.type === 'save' && path) {
          // Strip the '*' which only indicates the file is modified on the server
          path = path.replace(/\*$/, '')
        }
        this.selectedFile = path
        // Select the Submit button so return opens the file
        setTimeout(() => {
          this.$refs.submitBtn.$el.focus()
        }, 100)
      }
    },
    // Files currently shown in the tree, in display order. While searching
    // every file whose path matches is shown, otherwise only the files in
    // open folders.
    visibleFiles: function () {
      const search = this.search?.toLowerCase()
      const result = []
      const walk = (nodes) => {
        for (const node of nodes) {
          if (node.children) {
            if (search || node.isOpen) walk(node.children)
          } else if (!search || node.path.toLowerCase().includes(search)) {
            result.push(node.path)
          }
        }
      }
      walk(this.items)
      return result
    },
    // Up / Down move the selection through the visible files so the
    // dialog can be driven from the search box. Enter then opens it.
    moveSelection: function (event, delta) {
      if (this.type !== 'open' || this.disableButtons) return
      const files = this.visibleFiles()
      if (files.length === 0) return
      event.preventDefault()
      const index = files.indexOf(this.selectedFile)
      let next
      if (index === -1) {
        next = delta > 0 ? 0 : files.length - 1
      } else {
        next = (index + delta + files.length) % files.length
      }
      this.selectedFile = files[next]
      this.$nextTick(() => {
        this.$refs.treeContainer
          ?.querySelector(`[data-path="${CSS.escape(this.selectedFile)}"]`)
          ?.scrollIntoView({ block: 'nearest' })
      })
    },
    findItem: function (items, id) {
      for (let item of items) {
        if (item.id === id) {
          return item.path
        }
        if (item.children) {
          const found = this.findItem(item.children, id)
          if (found) {
            return found
          }
        }
      }
      return null
    },
    exists: function (root, name) {
      let found = false
      for (let item of root) {
        if (item.path === name) {
          return true
        }
        if (item.path.length > 1) {
          if (item.path[item.path.length - 1] === '*') {
            // Try without the star too
            if (item.path.slice(0, item.path.length - 1) === name) {
              return true
            }
          }
        }
        if (item.children) {
          found = found || this.exists(item.children, name)
        }
      }
      return found
    },
    success: function () {
      // Only process the success call if a file is selected and no error
      if (
        this.selectedFile !== null &&
        this.error === null &&
        !this.disableButtons
      ) {
        if (this.type === 'open') {
          this.openSuccess()
        } else {
          this.saveSuccess()
        }
      }
    },
    deleteTemp: function () {
      this.$dialog
        .confirm(`Are you sure you want to delete all the temporary files?`, {
          okText: 'Delete',
          cancelText: 'Cancel',
        })
        .then((dialog) => {
          return Api.delete('/script-api/scripts/temp_files')
        })
        .then((response) => {
          this.$emit('clear-temp')
          void this.loadFiles('__TEMP__')
        })
        .catch((error) => {
          this.$notify.serious({
            title: 'Error',
            body: `Failed to remove script temporary files due to ${error}`,
          })
        })
    },
    openSuccess: function () {
      // Disable the buttons because the API call can take a bit
      this.disableButtons = true
      Api.get(`${this.apiUrl}/${this.selectedFile}`)
        .then((response) => {
          const file = {
            name: this.selectedFile,
            contents: response.data.contents,
          }
          if (response.data.suites) {
            file['suites'] = JSON.parse(response.data.suites)
          }
          if (response.data.error) {
            file['error'] = response.data.error
          }
          if (response.data.success) {
            file['success'] = response.data.success
          }
          const locked = response.data.locked
          const breakpoints = response.data.breakpoints
          this.$emit('file', { file, locked, breakpoints })
          this.clear()
        })
        .catch((error) => {
          this.$emit('error', `Failed to open ${this.selectedFile}. ${error}`)
          this.clear()
        })
    },
    saveSuccess: function () {
      const found = this.exists(this.items, this.selectedFile)
      if (found) {
        this.$dialog
          .confirm(`Are you sure you want to overwrite: ${this.selectedFile}`, {
            okText: 'Overwrite',
            cancelText: 'Cancel',
          })
          .then((dialog) => {
            this.$emit('filename', this.selectedFile)
            this.clear()
          })
          .catch((error) => {}) // Cancel, do nothing
      } else {
        this.$emit('filename', this.selectedFile)
        this.clear()
      }
    },
    insertFile: function (root, level, path) {
      let parts = path.split('/')
      // When there is only 1 part we're at the root so push the filename
      if (parts.length === 1) {
        root.push({
          id: this.filepath,
          title: parts[0],
          file: 'ruby',
          path: this.filepath,
        })
        return
      }
      // Look for the first part of the path
      const index = root.findIndex((item) => item.title === parts[0])
      if (index === -1) {
        // Name not found so push the item and add a children array
        root.push({
          id: this.filepath
            .split('/')
            .slice(0, level - 1)
            .join('/'),
          title: parts[0],
          children: [],
          path: this.filepath
            .split('/')
            .slice(0, level - 1)
            .join('/'),
        })
        this.insertFile(
          root[root.length - 1].children, // Start from the node we just added
          level + 1,
          parts.slice(1).join('/'), // Strip the first part of the path
        )
      } else {
        // We already have something at this level so recursively
        // call the insertPart using the node we found and adjust the path
        this.insertFile(
          root[index].children,
          level + 1,
          parts.slice(1).join('/'),
        )
      }
    },
  },
}
</script>

<style>
.file-open-save-card {
  max-height: 90vh;
}
.file-open-save-card form {
  min-height: 0;
}
.tree-container {
  background-color: var(--color-background-base-default);
  padding: 10px;
  margin-top: 5px;
  max-height: 60vh;
  font-size: large;
}
.error-container {
  max-height: 10vh;
}
</style>
