const pause = document.querySelector('#pause');
const times = document.querySelectorAll('time');
function preview() {
  const delay = Number(pause.value);
  document.querySelector('output').value = delay + ' s';
  pause.setAttribute('aria-valuetext', delay + ' seconds');
  times.forEach((time, i) => {
    const seconds = i ? delay + (i - 1) * 2.5 : 0;
    time.textContent = seconds + ' s';
    time.dateTime = 'PT' + seconds + 'S';
    time.parentElement.style.setProperty('--start', seconds / 65 * 65 + '%');
  });
}
pause.addEventListener('input', preview);
preview();
