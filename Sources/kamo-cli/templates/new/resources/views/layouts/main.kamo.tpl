<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="csrf-token" content="{{ csrfToken }}">
    <title>@yield('title', appName)</title>
    <link rel="icon" href="/favicon.svg" type="image/svg+xml">
    <link rel="stylesheet" href="/css/app.css">
  </head>
  <body>
    @include('partials/nav')
    <main class="container">
      @flashMessage('notification')
        <p class="notice">{{ $message }}</p>
      @end
      @yield('content')
    </main>
  </body>
</html>
