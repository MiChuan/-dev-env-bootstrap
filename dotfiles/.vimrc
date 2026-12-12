" 零依赖 Vim 配置：只使用 Vim 内置功能，不依赖插件管理器
set nocompatible
filetype plugin indent on
syntax on

set encoding=utf-8
set fileencoding=utf-8

" 界面
set number
set relativenumber
set cursorline
set showcmd
set showmatch
set scrolloff=5
set sidescrolloff=5
set wrap
set linebreak
set breakindent
set laststatus=2

" 缩进
set expandtab
set tabstop=4
set shiftwidth=4
set softtabstop=4
set autoindent
set smartindent

" 搜索
set ignorecase
set smartcase
set incsearch
set hlsearch

" 编辑
set backspace=indent,eol,start
set mouse=a
set history=1000
set undofile

if !isdirectory($HOME . "/.vim/undo")
  call mkdir($HOME . "/.vim/undo", "p")
endif
set undodir=~/.vim/undo

if has("clipboard")
  set clipboard=unnamedplus
endif

" 键位
let mapleader = " "
nnoremap <leader>w :w<CR>
nnoremap <leader>q :q<CR>
nnoremap <Esc> :nohlsearch<CR><Esc>
