# encoding: UTF-8
require 'sketchup.rb'
require 'extensions.rb'

module IDTools
  unless file_loaded?(__FILE__)
    ext = SketchupExtension.new('室內設計工具箱', 'idtools_toolbox/main')
    ext.description = '牆體、系統櫃、天花板・踢腳板・線板產生器，DXF 平面圖自動建模（單位 cm）'
    ext.version = '1.1.0'
    ext.creator = 'Shu Heng Lin'
    ext.copyright = '© 2026 Shu Heng Lin · MIT License'
    Sketchup.register_extension(ext, true)
    file_loaded(__FILE__)
  end
end
