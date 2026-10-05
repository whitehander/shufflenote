var ExtensionPreprocessingJS = function() {};

ExtensionPreprocessingJS.prototype = {
  run: function(arguments) {
    arguments.completionFunction({
      title: document.title,
      url: window.location.href
    });
  },
  finalize: function() {}
};

var ExtensionPreprocessingJS = new ExtensionPreprocessingJS();
