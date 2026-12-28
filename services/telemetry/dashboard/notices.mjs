import { readFile, writeFile } from 'node:fs/promises'

const packages = ['react', 'react-dom', 'scheduler', 'lucide-react', '@fontsource-variable/manrope']
const sections = await Promise.all(packages.map(async name => {
  const license = await readFile('node_modules/' + name + '/LICENSE', 'utf8')
  return name + '\n\n' + license.trim()
}))
await writeFile('dist/NOTICE.txt', sections.join('\n\n' + '-'.repeat(60) + '\n\n') + '\n')
