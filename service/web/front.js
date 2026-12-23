import { sample } from './sample.js'
sample(document.getElementById('sample'), { still: matchMedia('(prefers-reduced-motion: reduce)').matches })
