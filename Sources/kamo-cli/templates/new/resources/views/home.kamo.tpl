@layout('layouts/main')

@section('title'){{ appName }}@end

@section('content')
  <h1>It works!</h1>
  <p class="lead">{{ appName }} is running on Kamo. This page is <code>resources/views/home.kamo</code>, rendered by <code>HomeController</code>.</p>

  <h2>Where things live</h2>
  <ul class="features">
    @each(feature in features)
      <li><strong>{{ feature.title }}</strong> <code>{{ feature.path }}</code></li>
    @end
  </ul>

  <h2>Next steps</h2>
  <ul>
    <li><code>kamo make:controller post --resource</code></li>
    <li><code>kamo make:model post --migration</code> then <code>kamo migration:run</code></li>
    <li><code>kamo routes</code> lists every route</li>
  </ul>
@end
